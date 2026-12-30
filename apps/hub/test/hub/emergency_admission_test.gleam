//// The first request of the local user at the hub of a company, by the token
//// or a key, and what the ways out of the emergency account leave them.

import gleam/erlang/process
import gleam/http.{Get}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/api_session_support
import hub/context.{type Context}
import hub/emergency
import hub/emergency_support
import hub/key_support
import hub/router
import hub/support
import people
import pog
import rights
import storage
import wisp/simulate

/// A role in a team alone, with none in the company.
pub fn a_left_over_team_role_goes_before_the_token_counts_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  lead_of_a_team(context, admin)
  assert ask(context, support.access_token, "/api/v1/people") == 403
  assert holds(context) == []
}

pub fn a_left_over_team_role_goes_before_a_program_key_counts_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  let key = key_support.key(context, people.local_user.id)
  lead_of_a_team(context, admin)
  assert ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
    == 200
  assert holds(context) == []
}

pub fn a_left_over_administrator_goes_before_a_program_key_counts_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  let key = key_support.key(context, people.local_user.id)
  emergency_support.left_over(context, admin)
  lead_of_a_team(context, admin)
  assert ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
    == 200
  assert holds(context) == []
}

pub fn both_ways_out_take_the_team_roles_too_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  let key = key_support.key(context, people.local_user.id)
  emergency_support.switch(context, True)
  lead_of_a_team(context, admin)
  // While the account is on, what it holds stays.
  assert ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
    == 200
  assert list.length(holds(context)) == 2
  emergency_support.switch(context, False)
  assert holds(context) == []

  emergency_support.switch(context, True)
  lead_of_a_team(context, admin)
  let assert Ok(_) = emergency_support.signs_in_with_company(context, admin)
  assert holds(context) == []
  assert ask(context, support.access_token, "/api/v1/people") == 403
  assert ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
    == 200
  assert holds(context) == []
}

/// The store takes no role away. Nothing is let in until it does, and neither
/// way out counts as taken.
pub fn a_store_that_cannot_take_the_roles_lets_nobody_in_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  let key = key_support.key(context, people.local_user.id)
  emergency_support.left_over(context, admin)
  refuse_withdrawals(context.database)
  let token = ask(context, support.access_token, "/api/v1/people")
  let program =
    ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
  let off = emergency.switch(context.database, on: False, company: True)
  let signed_in = emergency_support.signs_in_with_company(context, admin)
  allow_withdrawals(context.database)
  assert token >= 500
  assert program >= 500
  assert result.is_error(off)
  assert result.is_error(signed_in)
  assert holds(context) != []
  assert ask(context, key.secret, "/api/v1/keys/" <> key.id <> "/notifications")
    == 200
  assert holds(context) == []
}

/// The sign-in that would end the account is no sign-in until it has.
pub fn an_administrator_is_refused_while_the_account_cannot_end_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  emergency_support.switch(context, True)
  let subject = api_session_support.fresh_subject()
  let _ = api_session_support.through_provider(context, subject, "Bob")
  let assert Ok(everybody) = people.everybody(context.people)
  let assert Ok(bob) =
    list.find(everybody, fn(one) { one.person.subject == subject })
  let store = rights.postgres(context.database)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: bob.person.id,
      role: Some(rights.Lead),
      seen: 0,
      person: people.local_user.id,
    )
  refuse_withdrawals(context.database)
  let refused = api_session_support.through_provider(context, subject, "Bob")
  allow_withdrawals(context.database)
  let still_on = emergency.is_on(context)
  let signed_in = api_session_support.through_provider(context, subject, "Bob")
  let ended = emergency.is_on(context)
  let assert Ok(Nil) =
    rights.remove_person(store, member: bob.person.id, by: "installation")
  assert api_session_support.session_of(refused) == None
  assert still_on == Ok(True)
  assert api_session_support.session_of(signed_in) != None
  assert ended == Ok(False)
}

/// `emergency on` commits between the look for a grant and the withdrawal.
pub fn a_grant_made_meanwhile_is_not_taken_back_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  emergency_support.left_over(context, admin)
  let local = people.local_user.id
  let other = support.start_database()
  let answers = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(
      context.database,
      on_failure: fn(_) { rights.TryAgain },
      run: fn(transaction) {
        let store = rights.in_transaction(transaction)
        use Nil <- result.try(rights.remove_person(
          store,
          member: local,
          by: "installation",
        ))
        use _ <- result.map(rights.emergency_administrator(store, person: local))
        process.spawn(fn() {
          process.send(answers, emergency.withdraw_left_over(other.data))
        })
        // It sees the role from before and waits for this transaction.
        process.sleep(500)
      },
    )
  let assert Ok(Ok(Nil)) = process.receive(answers, 5000)
  process.send_exit(other.pid)
  assert emergency.is_on(context) == Ok(True)
  emergency_support.switch(context, False)
}

/// The scopes where the local user may write, their own aside.
fn holds(context: Context) -> List(String) {
  let assert Ok(scopes) =
    rights.scopes(
      rights.postgres(context.database),
      person: people.local_user.id,
      action: rights.Write,
    )
  list.filter(scopes, fn(scope) { !string.starts_with(scope, "personal/") })
}

fn lead_of_a_team(context: Context, admin: String) -> Nil {
  let store = rights.postgres(context.database)
  let team = support.fresh("t")
  let assert Ok(_) = rights.create_team(store, team:, person: admin)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "team/" <> team,
      member: people.local_user.id,
      role: Some(rights.Lead),
      seen: 0,
      person: admin,
    )
  Nil
}

fn ask(context: Context, secret: String, path: String) -> Int {
  let answer =
    simulate.request(Get, path)
    |> simulate.header("authorization", "Bearer " <> secret)
    |> router.handle(context)
  answer.status
}

fn refuse_withdrawals(database: pog.Connection) -> Nil {
  run(
    database,
    "create or replace function refuse_withdrawal() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run(
    database,
    "create trigger refuse_withdrawal before insert on rights.role_change
     for each row when (new.person = 'local' and new.role is null)
     execute function refuse_withdrawal()",
  )
}

fn allow_withdrawals(database: pog.Connection) -> Nil {
  run(database, "drop trigger refuse_withdrawal on rights.role_change")
  run(database, "drop function refuse_withdrawal()")
}

fn run(database: pog.Connection, statement: String) -> Nil {
  let assert Ok(_) = pog.query(statement) |> pog.execute(database)
  Nil
}
