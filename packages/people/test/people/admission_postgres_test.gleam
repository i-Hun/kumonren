//// Who may enter: everybody whom the provider knows, or only whom an
//// administrator approved. On a real PostgreSQL.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import people
import people/action_log
import people/ports
import people/test_database
import people/test_database/sql
import pog

const approval = people.ApprovedOnly(first_administrator: None)

const open = people.Everybody(first_administrator: None)

fn with_store(run: fn(pog.Connection, people.Store) -> Nil) -> Nil {
  use database <- test_database.with_db
  run(database, people.postgres(database))
}

fn provider(subject: String) -> people.Provider {
  test_database.provider(process.new_subject(), subject, fn() {
    Ok(test_database.word(subject))
  })
}

/// Everybody on the list with this subject.
fn rows(store: people.Store, subject: String) -> List(people.Listed) {
  let assert Ok(everybody) = people.everybody(store)
  list.filter(everybody, fn(listed) { listed.person.subject == subject })
}

fn only(store: people.Store, subject: String) -> people.Listed {
  let assert [listed] = rows(store, subject)
  listed
}

pub fn a_first_sign_in_leaves_a_request_and_no_session_test() -> Nil {
  use database, store <- with_store
  let subject = test_database.fresh()
  let sign_in = fn() {
    test_database.sign_in_at(store, provider(subject), approval)
  }
  assert sign_in() == Error(people.AwaitingApproval)
  let waiting = only(store, subject)
  assert waiting.status == people.Waiting
  let id = waiting.person.id
  // The provider has just vouched for them, and that is not enough.
  assert people.is_active(store, person_id: id) == Ok(False)
  let assert Ok(sessions) = sql.count_sessions(database, id)
  assert sessions.rows == [sql.CountSessionsRow(0)]
  // The same request again.
  assert sign_in() == Error(people.AwaitingApproval)
  assert only(store, subject) == waiting
  let denied = #("sign_in", audit.Person(id), None, audit.Denied)
  assert action_log.who(database, "person/" <> id) == [denied, denied]
}

pub fn requests_at_the_same_time_make_one_row_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let sign_in = fn() {
    test_database.sign_in_at(store, provider(subject), approval)
  }
  assert test_database.at_once(list.repeat(sign_in, 5))
    == list.repeat(Error(people.AwaitingApproval), 5)
  assert only(store, subject).status == people.Waiting
}

pub fn an_approved_person_enters_at_the_next_sign_in_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let provider = provider(subject)
  let assert Error(people.AwaitingApproval) =
    test_database.sign_in_at(store, provider, approval)
  let id = only(store, subject).person.id
  assert people.enable(store, person_id: id, by: audit.Installation) == Ok(Nil)
  // It is no sign-in: the provider has to vouch anew.
  assert only(store, subject).status == people.MustSignIn
  assert people.is_active(store, person_id: id) == Ok(False)
  let assert Ok(signed_in) = test_database.sign_in_at(store, provider, approval)
  assert signed_in.person.id == id
  assert people.is_active(store, person_id: id) == Ok(True)
  let assert Ok(_) =
    people.resume_session(
      store,
      Some(provider),
      cookie: signed_in.cookie,
      unattended: False,
    )
  Nil
}

pub fn whoever_was_let_in_before_stays_test() -> Nil {
  use _, store <- with_store
  let provider = provider(test_database.fresh())
  let assert Ok(before) = test_database.sign_in_at(store, provider, open)
  let assert Ok(after) = test_database.sign_in_at(store, provider, approval)
  assert before.person == after.person
}

pub fn an_open_door_lets_in_who_waited_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let provider = provider(subject)
  let assert Error(people.AwaitingApproval) =
    test_database.sign_in_at(store, provider, approval)
  let assert Ok(_) = test_database.sign_in_at(store, provider, open)
  assert only(store, subject).status == people.Active
}

pub fn the_first_administrator_needs_no_approval_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let door =
    people.ApprovedOnly(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  assert test_database.sign_in_at(store, provider(test_database.fresh()), door)
    == Error(people.AwaitingApproval)
  let assert Ok(_) = test_database.sign_in_at(store, provider(subject), door)
  assert only(store, subject).status == people.Active
}

/// Both run during an update, and the one before knows no approval.
pub fn whoever_the_hub_before_this_one_adds_is_let_in_test() -> Nil {
  use database, store <- with_store
  let subject = test_database.fresh()
  let id = string.lowercase(test_database.fresh() <> test_database.fresh())
  let assert Ok(added) =
    sql.save_person_before_admission(
      database,
      id,
      test_database.issuer,
      subject,
      "Ada",
    )
  assert added.count == 1
  assert only(store, subject).status == people.Active
  let assert Ok(signed_in) =
    test_database.sign_in_at(store, provider(subject), approval)
  assert signed_in.person.id == id
}

pub fn the_local_user_signs_in_at_the_hub_before_this_one_test() -> Nil {
  use database, _ <- with_store
  let people.Person(id:, issuer:, subject:, name:) = people.local_user
  let assert Ok(saved) =
    sql.save_person_before_admission(database, id, issuer, subject, name)
  assert saved.count == 1
}

pub fn no_door_opens_for_who_is_shut_out_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let provider = provider(subject)
  let assert Error(people.AwaitingApproval) =
    test_database.sign_in_at(store, provider, approval)
  let id = only(store, subject).person.id
  // Also a person who waits is shut out.
  assert people.disable(store, person_id: id, by: audit.Installation) == Ok(Nil)
  assert only(store, subject).status == people.Disabled
  list.each(
    [
      approval,
      people.ApprovedOnly(Some(people.AdministratorSubject(subject))),
      open,
    ],
    fn(door) {
      assert test_database.sign_in_at(store, provider, door)
        == Error(people.PersonDisabled)
    },
  )
  assert only(store, subject).status == people.Disabled
  // One step lets them in again.
  assert people.enable(store, person_id: id, by: audit.Installation) == Ok(Nil)
  let assert Ok(_) = test_database.sign_in_at(store, provider, approval)
  Nil
}

/// Background work: whoever waits counts like somebody shut out, also below the
/// rules, where the database is asked.
pub fn whoever_waits_gets_no_grant_and_starts_nothing_test() -> Nil {
  use _, store <- with_store
  let subject = test_database.fresh()
  let provider = provider(subject)
  assert test_database.sign_in_at(store, provider, approval)
    == Error(people.AwaitingApproval)
  let id = only(store, subject).person.id
  let background = people.background(store, Some(provider))
  assert background.may_start(id) == Error(people.PersonDisabled)
  assert background.may_go_on(id) == Ok(False)
  assert test_database.give(store, provider, id) == Error(people.PersonDisabled)
  assert store.grants.give(id, <<"sealed":utf8>>) == Ok(ports.GrantBarred)
  assert background.grant(id) == Ok(people.Absent)
}
