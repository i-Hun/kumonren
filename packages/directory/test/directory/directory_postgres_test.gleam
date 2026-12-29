//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import directory.{NewGroup, NewUser, Search}
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage

/// Runs in one transaction, which is rolled back at the end.
fn with_copy(run: fn(directory.Store) -> Nil) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 2)
  let assert Ok(started) = pog.start(config)
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(started.data, fn(transaction) {
      let copy = directory.postgres(transaction)
      let assert Ok(Nil) = directory.lock(copy)
      run(copy)
      Error(Nil)
    })
  process.send_exit(started.pid)
}

fn unique(name: String) -> String {
  name <> "-" <> int.to_string(int.random(1_000_000_000))
}

pub fn a_person_is_found_replaced_removed_and_named_again_test() -> Nil {
  use copy <- with_copy
  let name = unique("ann")
  let ann = NewUser(name, Some(unique("x")), "Ann", True)
  let assert Ok(made) = directory.create_user(copy, ann, subject: None)
  assert directory.user(copy, made.id) == Ok(made)
  assert directory.users(copy, Search("", name, "")) == Ok([made])
  assert directory.create_user(copy, ann, subject: None)
    == Error(directory.Taken("externalId"))

  let renamed = NewUser(..ann, name: "Ann L.", active: False)
  let assert Ok(changed) =
    directory.replace_user(copy, made.id, renamed, subject: None)
  assert changed.name == "Ann L." && !changed.active

  let assert Ok(Nil) = directory.set_shut(copy, made.id, True)
  let assert Ok(_) = directory.remove_user(copy, made.id)
  assert directory.user(copy, made.id) == Error(directory.NotFound)
  assert directory.remove_user(copy, made.id) == Error(directory.NotFound)

  let assert Ok(back) = directory.create_user(copy, ann, subject: None)
  assert back.id == made.id
  assert back.shut
}

pub fn a_group_keeps_its_members_until_they_are_removed_test() -> Nil {
  use copy <- with_copy
  let user = fn(name: String) -> String {
    let name = unique(name)
    let new = NewUser(name, None, name, True)
    let assert Ok(made) = directory.create_user(copy, new, subject: None)
    made.id
  }
  let #(ann, bob) = #(user("ann"), user("bob"))
  let name = unique("Engineering")
  let assert Ok(group) =
    directory.create_group(copy, NewGroup(name, Some("g-1"), [ann, bob]))
  assert directory.group_names(copy, ann) == Ok([name])
  let assert Ok(found) = directory.group(copy, group.id)
  assert list.length(found.members) == 2

  let assert Ok(_) =
    directory.replace_group(copy, group.id, NewGroup(name, None, [bob]))
  assert directory.group_names(copy, ann) == Ok([])
  let assert Ok(_) = directory.remove_user(copy, bob)
  let assert Ok(left) = directory.group(copy, group.id)
  assert left.members == []
  let assert Ok(_) = directory.remove_group(copy, group.id)
  assert directory.group(copy, group.id) == Error(directory.NotFound)
}

pub fn a_subject_is_learnt_once_and_names_one_person_test() -> Nil {
  use copy <- with_copy
  let lookup = unique("oid")
  let new = NewUser(unique("ann"), Some(lookup), "Ann", True)
  let assert Ok(made) = directory.create_user(copy, new, subject: None)
  let subject = unique("sub")
  let assert Ok(Some(learnt)) = directory.learn_subject(copy, lookup:, subject:)
  assert learnt.user.subject == Some(subject)
  assert learnt.before == None
  assert directory.learn_subject(copy, lookup:, subject:) == Ok(None)
  assert directory.learn_subject(copy, lookup: unique("x"), subject: "s")
    == Ok(None)

  // The same subject under another value: the latest sign-in says who it is.
  let other = unique("oid")
  let new = NewUser(unique("bob"), Some(other), "Bob", True)
  let assert Ok(_) = directory.create_user(copy, new, subject: None)
  let assert Ok(Some(_)) =
    directory.learn_subject(copy, lookup: other, subject:)
  let assert Ok(first) = directory.user(copy, made.id)
  assert first.subject == None
}
