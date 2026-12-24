import gleam/option.{None, Some}
import mattermost
import mattermost/database

fn code(store: mattermost.Store, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(store, person)
  code
}

pub fn a_code_links_once_test() -> Nil {
  use store, _ <- database.with_store
  let #(person, user) = #(database.fresh(), database.fresh())
  let code = code(store, person)
  assert mattermost.person_of(store, user) == Ok(None)
  assert mattermost.link(store, code, user) == Ok(Some(person))
  assert mattermost.person_of(store, user) == Ok(Some(person))
  assert mattermost.link(store, code, database.fresh()) == Ok(None)
}

pub fn a_wrong_or_replaced_code_links_nobody_test() -> Nil {
  use store, _ <- database.with_store
  let person = database.fresh()
  let first = code(store, person)
  let second = code(store, person)
  assert first != second
  assert mattermost.link(store, first, database.fresh()) == Ok(None)
  assert mattermost.link(store, "nonsense", database.fresh()) == Ok(None)
}

pub fn an_expired_code_links_nobody_test() -> Nil {
  use store, _ <- database.with_store
  let assert Ok(code) =
    mattermost.issue_code_for(store, database.fresh(), ttl_seconds: -1)
  assert mattermost.link(store, code, database.fresh()) == Ok(None)
}

pub fn a_new_link_replaces_the_old_one_on_both_sides_test() -> Nil {
  use store, _ <- database.with_store
  let #(ann, bob) = #(database.fresh(), database.fresh())
  let #(first, second) = #(database.fresh(), database.fresh())
  let assert Ok(Some(_)) = mattermost.link(store, code(store, ann), first)
  let assert Ok(Some(_)) = mattermost.link(store, code(store, ann), second)
  assert mattermost.person_of(store, first) == Ok(None)
  let assert Ok(Some(_)) = mattermost.link(store, code(store, bob), second)
  assert mattermost.person_of(store, second) == Ok(Some(bob))
  let assert Ok(Some(_)) = mattermost.link(store, code(store, ann), first)
  assert mattermost.person_of(store, first) == Ok(Some(ann))
  assert mattermost.person_of(store, second) == Ok(Some(bob))
}

pub fn unlinking_removes_the_link_and_the_open_code_test() -> Nil {
  use store, _ <- database.with_store
  let #(person, user) = #(database.fresh(), database.fresh())
  let assert Ok(Some(_)) = mattermost.link(store, code(store, person), user)
  let open = code(store, person)
  assert mattermost.unlink(store, person) == Ok(Nil)
  assert mattermost.person_of(store, user) == Ok(None)
  assert mattermost.link(store, open, user) == Ok(None)
}
