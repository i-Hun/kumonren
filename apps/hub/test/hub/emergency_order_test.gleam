//// The emergency account and whoever shuts a person out at the same moment:
//// both lock the person first and the roles of the company after, so that one
//// waits for the other and neither fails.

import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/result
import hub/api_session_support
import hub/context.{type Context, Context}
import hub/emergency
import hub/emergency_support
import hub/support
import people
import rights
import storage

pub fn an_administrator_signs_in_while_their_account_is_changed_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  let assert Ok(person) = people.find_person(context.people, person_id: admin)
  emergency_support.switch(context, True)
  let answer =
    while_locked(context, admin, fn(context) {
      api_session_support.through_provider(context, person.subject, person.name)
    })
  assert api_session_support.session_of(answer) != None
  assert emergency.is_on(context) == Ok(False)
}

pub fn the_account_is_entered_while_the_local_user_is_held_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  emergency_support.switch(context, True)
  let _ = emergency_support.entered(context)
  let signed_in = while_locked(context, people.local_user.id, emergency.sign_in)
  let assert Ok(Some(_)) = signed_in
  emergency_support.switch(context, False)
}

/// Runs `sign_in` beside a transaction that locks this person and a moment
/// later the company, which must succeed.
fn while_locked(
  context: Context,
  person_id: String,
  sign_in: fn(Context) -> answer,
) -> answer {
  let other = support.start_database()
  let elsewhere =
    Context(
      ..context,
      database: other.data,
      people: people.postgres(other.data),
    )
  let answers = process.new_subject()
  let held =
    storage.transaction(
      context.database,
      on_failure: fn(_) { rights.TryAgain },
      run: fn(transaction) {
        let assert Ok(_) = people.lock_active(transaction, person_id:)
        process.spawn(fn() { process.send(answers, sign_in(elsewhere)) })
        // Until it waits for the person.
        process.sleep(500)
        rights.check_locked(
          transaction,
          person: person_id,
          action: rights.Use,
          scope: "personal/" <> person_id,
        )
      },
    )
  let answer = process.receive(answers, 8000)
  process.send_exit(other.pid)
  assert held == Ok(Nil)
  let assert Ok(answer) = answer |> result.replace_error("no answer")
  answer
}
