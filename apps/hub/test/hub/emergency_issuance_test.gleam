//// When a session of the emergency account is made and ended, what a sign-in
//// with the company leaves when it cannot end the account, and what a role from
//// before opens to the token and to a key.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Get}
import gleam/http/response
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{Browser}
import hub/company_people
import hub/context.{type Context, Context}
import hub/emergency
import hub/emergency_support
import hub/router
import hub/support
import people
import pog
import rights
import storage
import wisp.{type Response}
import wisp/simulate

/// The request has seen the account on. `emergency off` commits before the
/// session is made, so there is none, and the request says so.
pub fn a_session_asked_for_while_the_account_ends_is_not_made_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  emergency_support.switch(context, True)
  let local = people.local_user.id
  let other = support.start_database()
  let elsewhere =
    Context(
      ..context,
      database: other.data,
      people: people.postgres(other.data),
    )
  let answers = process.new_subject()
  let assert Ok(early) =
    storage.transaction(
      context.database,
      on_failure: fn(_) { rights.TryAgain },
      run: fn(transaction) {
        use Nil <- result.try(rights.check_locked(
          transaction,
          person: local,
          action: rights.Use,
          scope: "personal/" <> local,
        ))
        process.spawn(fn() {
          process.send(
            answers,
            emergency_support.sign_in(elsewhere, support.access_token),
          )
        })
        // It waits for this transaction before it makes anything.
        let early = process.receive(answers, 700)
        use Nil <- result.map(rights.remove_person(
          rights.in_transaction(transaction),
          member: local,
          by: "installation",
        ))
        early
      },
    )
  assert early == Error(Nil)
  let assert Ok(answer) = process.receive(answers, 5000)
  process.send_exit(other.pid)
  assert answer.status == 409
  assert sessions_of(context, local) == 0
}

/// The rows stay when they cannot be deleted, and open nothing: not after
/// `emergency on` either, and under neither name of the cookie. Deleting them
/// later keeps the session of the grant of now and those of other people.
pub fn what_is_left_of_a_retired_grant_opens_nothing_test() -> Nil {
  use context, admin, admin_id <- emergency_support.with_company
  let local = people.local_user.id
  emergency_support.switch(context, True)
  let old = emergency_support.entered(context)
  let renamed = emergency_support.entered(context)
  refuse_tidying(context.database)
  let off = emergency.switch(context.database, on: False, company: True)
  let while_off = me(context, old.cookie)
  let on = emergency.switch(context.database, on: True, company: True)
  let new = emergency_support.entered(context)
  let while_on = me(context, old.cookie)
  allow_tidying(context.database)

  let assert Ok(told) = off
  assert string.contains(told, "Emergency access is off.")
  assert string.contains(told, "were not deleted")
  assert result.is_ok(on)
  assert while_off == 401
  assert while_on == 401
  assert sessions_of(context, local) == 3

  let as_person =
    string.replace(
      renamed.cookie,
      emergency_support.cookie_name,
      "__Host-kumonren=",
    )
  assert me(context, as_person) == 401

  assert emergency.tidy(context.database) == None
  assert sessions_of(context, local) == 1
  assert me(context, new.cookie) == 200
  assert sessions_of(context, admin_id) == 1
  assert me(context, admin.cookie) == 200
}

/// Without the company sign-in a row of the recovery account is no session of
/// the local user, although an ordinary one of theirs holds.
pub fn a_left_over_row_opens_nothing_without_the_company_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  emergency_support.switch(context, True)
  let old = emergency_support.entered(context)
  refuse_tidying(context.database)
  let off = emergency.switch(context.database, on: False, company: True)
  allow_tidying(context.database)
  let personal = Context(..context, company: None)
  let as_person =
    string.replace(old.cookie, emergency_support.cookie_name, "kumonren=")

  assert result.is_ok(off)
  assert sessions_of(context, people.local_user.id) == 1
  assert me(personal, as_person) == 401
  assert me(personal, old.cookie) == 401
  assert me(personal, api_session_support.sign_in(personal).cookie) == 200
  // The database is shared: later tests count the rows of the local user.
  run(
    context.database,
    "delete from people.browser_session where person_id = 'local'",
  )
}

/// The role is what ends the account: the sign-in of an administrator counts
/// although the rows of its sessions stay.
pub fn an_administrator_ends_it_although_its_rows_stay_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  let subject = api_session_support.fresh_subject()
  let bob = an_administrator(context, subject)
  emergency_support.switch(context, True)
  let old = emergency_support.entered(context)
  refuse_tidying(context.database)
  let answer = api_session_support.through_provider(context, subject, "Bob")
  let on = emergency.is_on(context)
  let with_the_old = me(context, old.cookie)
  allow_tidying(context.database)

  assert api_session_support.session_of(answer) != None
  assert on == Ok(False)
  assert with_the_old == 401
  assert sessions_of(context, people.local_user.id) == 1
  no_longer(context, bob)
}

/// Both ways of a sign-in with the company: no session, no record of one.
pub fn an_administrator_leaves_nothing_when_the_account_cannot_end_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  let subject = api_session_support.fresh_subject()
  let bob = an_administrator(context, subject)
  emergency_support.switch(context, True)
  let before = sessions_of(context, bob)
  let mark = log.mark(context.database)
  refuse_withdrawals(context.database)
  let browser = api_session_support.through_provider(context, subject, "Bob")
  let terminal = in_a_terminal(context, subject)
  allow_withdrawals(context.database)

  api_session_support.sign_in_failed(browser, "no_answer")
  api_session_support.sign_in_failed(terminal, "no_answer")
  assert sessions_of(context, bob) == before
  assert log.named(log.after(context.database, mark), "sign_in") == []
  assert emergency.is_on(context) == Ok(True)

  // The same two ways, once the role can be taken away.
  assert in_a_terminal(context, subject).status == 200
  assert emergency.is_on(context) == Ok(False)
  assert sessions_of(context, bob) == before + 1
  no_longer(context, bob)
}

/// The account is off and a role from before stays with the local user: the
/// sign-in that cannot take it away hands out nothing, even where the row of
/// its session cannot be deleted either.
pub fn a_refused_sign_in_hands_out_no_session_test() -> Nil {
  use context, _, _ <- emergency_support.with_company
  let subject = api_session_support.fresh_subject()
  let bob = an_administrator(context, subject)
  emergency_support.left_over(context, bob)
  refuse_withdrawals(context.database)
  run(
    context.database,
    "create or replace function refuse_sign_out() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run(
    context.database,
    "create trigger refuse_sign_out before delete on people.browser_session
     for each row when (old.person_id <> 'local')
     execute function refuse_sign_out()",
  )
  let browser = api_session_support.through_provider(context, subject, "Bob")
  let terminal = in_a_terminal(context, subject)
  run(
    context.database,
    "drop trigger refuse_sign_out on people.browser_session",
  )
  run(context.database, "drop function refuse_sign_out()")
  allow_withdrawals(context.database)

  api_session_support.sign_in_failed(browser, "no_answer")
  api_session_support.sign_in_failed(terminal, "no_answer")
  assert in_a_terminal(context, subject).status == 200
  no_longer(context, bob)
}

/// The administrator that the settings name is appointed although the account
/// is on, and their sign-in ends it: all of it, or nothing.
pub fn the_named_first_administrator_ends_the_account_test() -> Nil {
  use database <- support.with_database
  let #(context, _, _) =
    api_session_support.company(support.hub(database, None), "Ann")
  let subject = api_session_support.fresh_subject()
  let named = Some(people.AdministratorSubject(subject))
  let context =
    Context(..context, door: people.Everybody(first_administrator: named))
  emergency_support.switch(context, True)
  let mark = log.mark(database)
  refuse_withdrawals(database)
  let refused = api_session_support.through_provider(context, subject, "Bob")
  allow_withdrawals(database)

  assert api_session_support.session_of(refused) == None
  assert log.named(log.after(database, mark), "sign_in") == []
  assert emergency.is_on(context) == Ok(True)

  let answer = api_session_support.through_provider(context, subject, "Bob")
  assert api_session_support.session_of(answer) != None
  assert emergency.is_on(context) == Ok(False)
  let bob = id_of(context, subject)
  assert rights.require_administrator(rights.postgres(database), person: bob)
    == Ok(Nil)
  no_longer(context, bob)
}

fn no_longer(context: Context, person_id: String) -> Nil {
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(context.database),
      member: person_id,
      by: "installation",
    )
  Nil
}

fn an_administrator(context: Context, subject: String) -> String {
  let _ = api_session_support.through_provider(context, subject, "Bob")
  let bob = id_of(context, subject)
  emergency_support.switch(context, True)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(context.database),
      scope: "company",
      member: bob,
      role: Some(rights.Lead),
      seen: 0,
      person: people.local_user.id,
    )
  emergency_support.switch(context, False)
  bob
}

fn id_of(context: Context, subject: String) -> String {
  let assert Ok(everybody) = people.everybody(context.people)
  let assert Ok(found) =
    list.find(everybody, fn(one) { one.person.subject == subject })
  found.person.id
}

fn in_a_terminal(context: Context, subject: String) -> Response {
  let provider = api_session_support.provider(subject, "Bob")
  let context = Context(..context, company: Some(provider))
  let begun = router.handle(simulate.request(Get, "/login/terminal"), context)
  let assert Ok(address) = response.get_header(begun, "location")
  let assert Ok(#("", state)) =
    string.split_once(address, company_people.sign_in_page)
  let callback = "/" <> string.join(context.callback_path, "/")
  simulate.request(Get, callback <> "?code=good&state=" <> state)
  |> simulate.header("cookie", log.cookie(begun))
  |> router.handle(context)
}

fn me(context: Context, cookie: String) -> Int {
  let browser = Browser(cookie, "")
  let answer =
    api_session_support.ask(browser, Get, "/api/v1/me")
    |> router.handle(context)
  answer.status
}

fn sessions_of(context: Context, person_id: String) -> Int {
  let assert Ok(pog.Returned(rows: [count], ..)) =
    pog.query(
      "select count(*)::int from people.browser_session where person_id = $1",
    )
    |> pog.parameter(pog.text(person_id))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(context.database)
  count
}

/// No row of a session of the local user can be deleted.
fn refuse_tidying(database: pog.Connection) -> Nil {
  run(
    database,
    "create or replace function refuse_tidying() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run(
    database,
    "create trigger refuse_tidying before delete on people.browser_session
     for each row when (old.person_id = 'local')
     execute function refuse_tidying()",
  )
}

fn allow_tidying(database: pog.Connection) -> Nil {
  run(database, "drop trigger refuse_tidying on people.browser_session")
  run(database, "drop function refuse_tidying()")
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
