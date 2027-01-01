//// A change of the directory for more people than one step takes concerns these
//// people and nobody else, and goes on until they have what the directory says.

import directory
import directory_settings
import gleam/http.{Post, Put}
import gleam/list
import gleam/option.{None, Some}
import hub/context.{Context}
import hub/directory_settle
import hub/directory_staff_support.{type Staff} as crowd
import hub/sign_in_settings_support.{type World} as fixture
import hub/sign_in_ways
import hub/support
import people
import rights
import storage

fn store(world: World, roles: List(String), revision: Int) -> Int {
  let assert Ok(Some(_)) =
    directory_settings.save(
      world.database,
      directory_settings.settings("sub", roles, [], revision),
    )
  let assert Ok(Some(saved)) = directory_settings.read(world.database)
  saved.revision
}

/// The first one has no role, as after an administrator took it away. The second
/// one is let in by hand: the directory says that they left.
fn changed_by_hand(world: World) -> Staff {
  let staff = crowd.staff(world, 2)
  let assert [_, left] = staff.users
  let copy = directory.postgres(world.database)
  let assert Ok(user) = directory.user(copy, left)
  let assert Ok(_) =
    directory.replace_user(
      copy,
      id: left,
      user: directory.NewUser(user.user_name, None, user.name, False),
      subject: user.subject,
    )
  staff
}

fn is_untouched(world: World, staff: Staff) -> Bool {
  let assert Ok(everybody) = people.everybody(world.context.people)
  let out =
    list.filter(everybody, fn(listed) {
      listed.status == people.Disabled
      && list.contains(staff.people, listed.person.id)
    })
  crowd.members(world, staff) == 0 && out == []
}

pub fn a_large_group_concerns_nobody_else_test() -> Nil {
  use world <- fixture.world
  let others = changed_by_hand(world)
  let staff = crowd.outside_the_group(world, 130)
  let _ = store(world, [crowd.role(others), crowd.role(staff)], 0)
  let assert #(201, body) =
    fixture.send(world, world.admin, Post, "directory-keys", None)
  let key = support.text_of(body, "key")
  let group =
    crowd.send_group(world, key, Post, "Groups", staff.group, staff.users)
  assert crowd.members(world, staff) == 130
  let _ = crowd.send_group(world, key, Put, "Groups/" <> group, staff.group, [])
  assert crowd.members(world, staff) == 0
  assert is_untouched(world, others)
}

/// The hub goes away before it has done anything for the members.
pub fn the_job_of_a_large_group_concerns_nobody_else_test() -> Nil {
  use world <- fixture.world
  let others = changed_by_hand(world)
  let staff = crowd.outside_the_group(world, 130)
  let _ = store(world, [crowd.role(others), crowd.role(staff)], 0)
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(world.database, fn(_) { Nil })
    let copy = directory.postgres(transaction)
    let assert Ok(group) =
      directory.create_group(
        copy,
        directory.NewGroup(staff.group, None, staff.users),
      )
    let assert Ok(Some(scim)) =
      sign_in_ways.directory(Context(..world.context, database: transaction))
    let assert Ok(directory_settle.Many(_)) =
      directory_settle.group_changed(transaction, scim, None, Some(group))
    Ok(Nil)
  }
  assert crowd.members(world, staff) == 0
  crowd.jobs_bring(world, fn() { crowd.members(world, staff) == 130 })
  assert is_untouched(world, others)
}

fn administrators(world: World, staff: Staff) -> Int {
  use person <- list.count(staff.people)
  rights.require_administrator(rights.postgres(world.database), person:)
  == Ok(Nil)
}

/// Another group makes the administrators now. The last one of before keeps the
/// role until there are others, and not longer.
pub fn no_administrator_of_the_group_of_before_is_left_test() -> Nil {
  use world <- fixture.world
  let before = crowd.staff(world, 2)
  let after = crowd.staff(world, 2)
  let gives = fn(staff: Staff) { [staff.group <> "=company:lead"] }
  let revision = store(world, gives(before), 0)
  directory_settle.begin(world.context, directory_settle.Everybody)
  assert administrators(world, before) == 2
  let all = rights.postgres(world.database)
  let remove = fn(person) {
    let assert Ok(Nil) =
      rights.remove_person(all, member: person, by: "installation")
    Nil
  }
  remove(world.admin_id)
  let _ = store(world, gives(after), revision)
  directory_settle.begin(world.context, directory_settle.Everybody)
  let found = #(administrators(world, before), administrators(world, after))
  list.each(list.append(before.people, after.people), remove)
  assert found == #(0, 2)
}
