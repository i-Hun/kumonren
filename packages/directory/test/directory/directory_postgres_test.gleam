//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import directory.{NewGroup, NewUser, Page, Search}
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage

fn with_database(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 2)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn with_copy(run: fn(directory.Store) -> Nil) -> Nil {
  use database <- with_database
  rolled_back(database, run)
}

/// Runs in one transaction, which is rolled back at the end.
fn rolled_back(
  database: pog.Connection,
  run: fn(directory.Store) -> Nil,
) -> Nil {
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(transaction) {
      let copy = directory.postgres(transaction)
      let assert Ok(Nil) = directory.lock(copy)
      run(copy)
      Error(Nil)
    })
  Nil
}

fn unique(name: String) -> String {
  name <> "-" <> int.to_string(int.random(1_000_000_000))
}

pub fn a_person_is_found_replaced_removed_and_named_again_test() -> Nil {
  use copy <- with_copy
  let name = unique("ann")
  let ann = NewUser(name, Some(unique("x")), "Ann", True)
  let subject = Some(unique("sub"))
  let assert Ok(made) = directory.create_user(copy, ann, subject:)
  assert !made.shut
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
  assert directory.replace_user(copy, made.id, ann, subject: None)
    == Error(directory.NotFound)

  let assert Ok(back) = directory.create_user(copy, ann, subject: None)
  assert back.id == made.id
  assert back.shut
  assert back.subject == subject
  assert back.active
  assert directory.user(copy, back.id) == Ok(back)
}

pub fn a_person_without_an_external_id_is_known_by_user_name_test() -> Nil {
  use copy <- with_copy
  let name = unique("ann")
  let new = NewUser(name, Some(""), "Ann", True)
  let assert Ok(made) = directory.create_user(copy, new, subject: None)
  assert made.external_id == None
  let assert Ok(Some(learnt)) =
    directory.learn_subject(copy, lookup: name, subject: unique("sub"))
  assert learnt.user.id == made.id
}

pub fn a_user_name_belongs_to_one_person_test() -> Nil {
  use copy <- with_copy
  let name = unique("ann")
  let new = NewUser(name, Some(unique("oid-ann")), "Ann", True)
  let assert Ok(ann) = directory.create_user(copy, new, subject: None)
  let other =
    NewUser(
      ..new,
      user_name: string.uppercase(name),
      external_id: Some(unique("oid-other")),
    )
  assert directory.create_user(copy, other, subject: None)
    == Error(directory.Taken("userName"))
  assert directory.users(copy, Search("", name, "")) == Ok([ann])
}

pub fn only_a_person_who_is_there_is_replaced_test() -> Nil {
  use copy <- with_copy
  let name = unique("ann")
  let new = NewUser(name, None, "Ann", True)
  assert directory.replace_user(copy, "missing-user", new, subject: None)
    == Error(directory.NotFound)
  assert directory.users(copy, Search("", name, "")) == Ok([])
}

pub fn a_replaced_person_cannot_take_another_persons_lookup_test() -> Nil {
  use copy <- with_copy
  let ann = NewUser(unique("ann"), Some(unique("oid-ann")), "Ann", True)
  let assert Ok(_) = directory.create_user(copy, ann, subject: None)
  let bob = NewUser(unique("bob"), Some(unique("oid-bob")), "Bob", True)
  let assert Ok(made) = directory.create_user(copy, bob, subject: None)
  assert directory.replace_user(
      copy,
      made.id,
      NewUser(..bob, external_id: ann.external_id),
      subject: None,
    )
    == Error(directory.Taken("externalId"))
  assert directory.user(copy, made.id) == Ok(made)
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
    directory.create_group(copy, NewGroup(name, Some("g-1"), [ann, bob, ann]))
  assert group.members == [ann, bob]
  assert directory.group_names(copy, [ann]) == Ok([#(ann, name)])
  let assert Ok(found) = directory.group(copy, group.id)
  assert list.sort(found.members, string.compare)
    == list.sort([ann, bob], string.compare)

  let assert Ok(_) =
    directory.replace_group(copy, group.id, NewGroup(name, None, [bob]))
  assert directory.group_names(copy, [ann]) == Ok([])
  let assert Ok(_) = directory.remove_user(copy, bob)
  let assert Ok(left) = directory.group(copy, group.id)
  assert left.members == []
  let assert Ok(_) = directory.remove_group(copy, group.id)
  assert directory.group(copy, group.id) == Error(directory.NotFound)
}

pub fn an_unknown_member_prevents_a_group_from_being_created_test() -> Nil {
  use copy <- with_copy
  let assert Ok(member) =
    directory.create_user(
      copy,
      NewUser(unique("ann"), None, "Ann", True),
      subject: None,
    )
  let name = unique("Engineering")
  let group = NewGroup(name, None, [member.id, "missing-user"])
  assert directory.create_group(copy, group)
    == Error(directory.Invalid("members"))
  assert directory.groups(copy, Search("", name, "")) == Ok([])

  // Neither may one come to a group that is there, nor one who was removed.
  let assert Ok(made) =
    directory.create_group(copy, NewGroup(..group, members: [member.id]))
  assert directory.replace_group(copy, made.id, group)
    == Error(directory.Invalid("members"))
  let assert Ok(_) = directory.remove_user(copy, member.id)
  assert directory.replace_group(
      copy,
      made.id,
      NewGroup(..group, members: [member.id]),
    )
    == Error(directory.Invalid("members"))
}

pub fn a_list_comes_in_pages_with_the_number_of_all_test() -> Nil {
  use copy <- with_copy
  let users =
    list.map(["ann", "bob", "cid"], fn(name) {
      let new = NewUser(unique(name), None, name, True)
      let assert Ok(made) = directory.create_user(copy, new, subject: None)
      made
    })
  let assert [_, bob, cid] = users
  let all = directory.everything
  let assert Ok(#([], total)) = directory.list_users(copy, all, Page(0, 0))
  assert directory.list_users(copy, all, Page(total - 2, 5))
    == Ok(#([bob, cid], total))
  assert directory.list_users(copy, all, Page(total, 5)) == Ok(#([], total))
  assert directory.list_users(
      copy,
      Search(..all, name: bob.user_name),
      Page(0, 5),
    )
    == Ok(#([bob], 1))

  let groups =
    list.map(["a", "b"], fn(name) {
      let new = NewGroup(unique(name), None, [bob.id])
      let assert Ok(made) = directory.create_group(copy, new)
      made
    })
  let assert [_, last] = groups
  let assert Ok(#([], total)) =
    directory.list_groups(copy, all, Page(0, 0), members: True)
  let end = Page(total - 1, 5)
  assert directory.list_groups(copy, all, end, members: True)
    == Ok(#([last], total))
  assert directory.list_groups(copy, all, end, members: False)
    == Ok(#([directory.Group(..last, members: [])], total))
}

pub fn a_name_belongs_to_one_group_test() -> Nil {
  use copy <- with_copy
  let name = unique("Engineering")
  let assert Ok(made) = directory.create_group(copy, NewGroup(name, None, []))
  assert directory.create_group(
      copy,
      NewGroup(string.uppercase(name), None, []),
    )
    == Error(directory.Taken("displayName"))
  assert directory.groups(copy, Search("", name, "")) == Ok([made])
}

pub fn only_a_group_that_is_there_is_replaced_test() -> Nil {
  use copy <- with_copy
  let name = unique("Engineering")
  let group = NewGroup(name, None, [])
  assert directory.replace_group(copy, "missing-group", group)
    == Error(directory.NotFound)
  assert directory.groups(copy, Search("", name, "")) == Ok([])
}

pub fn a_caller_rollback_discards_directory_writes_test() -> Nil {
  use database <- with_database
  let user_name = unique("ann")
  let group_name = unique("Engineering")
  let new = NewUser(user_name, None, "Ann", True)
  rolled_back(database, fn(copy) {
    let assert Ok(made) = directory.create_user(copy, new, subject: None)
    let assert Ok(_) =
      directory.create_group(copy, NewGroup(group_name, None, [made.id]))
    assert directory.group_names(copy, [made.id])
      == Ok([#(made.id, group_name)])
  })
  rolled_back(database, fn(copy) {
    assert directory.users(copy, Search("", user_name, "")) == Ok([])
    assert directory.groups(copy, Search("", group_name, "")) == Ok([])
  })
}

pub fn a_subject_is_learnt_once_and_names_one_person_test() -> Nil {
  use copy <- with_copy
  let lookup = unique("oid")
  let new = NewUser(unique("ann"), Some(lookup), "Ann", True)
  let assert Ok(made) = directory.create_user(copy, new, subject: None)
  let subject = unique("sub")
  assert directory.is_news(copy, lookup:, subject:) == Ok(True)
  let assert Ok(Some(learnt)) = directory.learn_subject(copy, lookup:, subject:)
  assert directory.is_news(copy, lookup:, subject:) == Ok(False)
  assert learnt.user.subject == Some(subject)
  assert learnt.before == None
  assert directory.learn_subject(copy, lookup:, subject:) == Ok(None)
  assert directory.learn_subject(copy, lookup: unique("x"), subject: "s")
    == Ok(None)

  // The same subject under another value: the latest sign-in says who it is.
  let other = unique("oid")
  let new = NewUser(unique("bob"), Some(other), "Bob", True)
  let assert Ok(_) = directory.create_user(copy, new, subject: None)
  assert directory.is_news(copy, lookup: other, subject:) == Ok(True)
  assert directory.is_news(copy, lookup: unique("x"), subject:) == Ok(True)
  assert directory.is_news(copy, lookup: unique("x"), subject: unique("s"))
    == Ok(False)
  let assert Ok(Some(_)) =
    directory.learn_subject(copy, lookup: other, subject:)
  let assert Ok(first) = directory.user(copy, made.id)
  assert first.subject == None
}
