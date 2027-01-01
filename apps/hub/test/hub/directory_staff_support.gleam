//// People of a company directory with a group that gives them a role, for the
//// tests of what follows from a change for many of them.

import directory
import envoy
import gleam/erlang/atom
import gleam/erlang/process
import gleam/http.{type Method, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import hub/directory_settle
import hub/router
import hub/sign_in_settings_support.{type World} as fixture
import hub/support
import jobs
import people
import rights
import storage
import wisp/simulate

pub const issuer = "https://login.example"

/// People of the directory, by their ids there and by their person ids, and the
/// name of a group that is to give them a role in a team.
pub type Staff {
  Staff(group: String, team: String, users: List(String), people: List(String))
}

pub fn staff(world: World, count: Int) -> Staff {
  let staff = outside_the_group(world, count)
  let group = directory.NewGroup(staff.group, None, staff.users)
  let assert Ok(_) =
    directory.create_group(directory.postgres(world.database), group)
  staff
}

pub fn outside_the_group(world: World, count: Int) -> Staff {
  let #(group, team) = #(support.fresh("staff"), "team/" <> support.fresh("t"))
  let assert Ok(#(users, people)) = {
    use transaction <- storage.transaction(world.database, fn(_) { Nil })
    let copy = directory.postgres(transaction)
    let assert Ok(Nil) = directory.lock(copy)
    let made =
      list.map(list.repeat(Nil, count), fn(_) {
        let subject = support.fresh("s")
        let assert Ok(user) =
          directory.create_user(
            copy,
            directory.NewUser(subject, None, "Ann", True),
            subject: Some(subject),
          )
        let assert Ok(person) =
          people.expect(transaction, issuer:, subject:, name: "Ann")
        #(user.id, person.person_id)
      })
    Ok(list.unzip(made))
  }
  Staff(group:, team:, users:, people:)
}

pub fn role(staff: Staff) -> String {
  staff.group <> "=" <> staff.team <> ":member"
}

pub fn save(world: World, staff: Staff) -> Int {
  json.object([
    #(
      "settings",
      json.object([
        #("claim", json.string("sub")),
        #("role_groups", json.array([role(staff)], json.string)),
        #("allowed_groups", json.array([], json.string)),
      ]),
    ),
    #("revision", json.null()),
  ])
  |> Some
  |> fixture.send(world, world.admin, Put, "directory-settings", _)
  |> fn(answer) { answer.0 }
}

pub fn members(world: World, staff: Staff) -> Int {
  use person <- list.count(staff.people)
  rights.check(
    rights.postgres(world.database),
    person:,
    action: rights.Use,
    scope: staff.team,
  )
  == Ok(Nil)
}

/// What the directory sends over SCIM about a group of these users. Gives its id.
pub fn send_group(
  world: World,
  key: String,
  method: Method,
  path: String,
  name: String,
  users: List(String),
) -> String {
  let members =
    json.array(users, fn(id) { json.object([#("value", json.string(id))]) })
  let answer =
    simulate.request(method, "/scim/v2/" <> path)
    |> simulate.string_body(
      json.object([#("displayName", json.string(name)), #("members", members)])
      |> json.to_string,
    )
    |> simulate.header("authorization", "Bearer " <> key)
    |> router.handle(world.context)
  assert answer.status < 300
  support.text_of(simulate.read_body(answer), "id")
}

/// The jobs that were left run as in the hub until this holds.
pub fn jobs_bring(world: World, holds: fn() -> Bool) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(actor.Started(pid:, ..)) =
    jobs.supervised_as("directory_settle_test", url, [
      directory_settle.worker(world.context),
    ]).start()
  assert eventually(holds, 100)
  process.unlink(pid)
  process.send_abnormal_exit(pid, atom.create("shutdown"))
}

fn eventually(holds: fn() -> Bool, tries: Int) -> Bool {
  case holds(), tries {
    True, _ -> True
    False, 0 -> False
    False, _ -> {
      process.sleep(100)
      eventually(holds, tries - 1)
    }
  }
}
