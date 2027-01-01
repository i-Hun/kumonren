//// A change of the directory meets other work of the hub on a second
//// connection, and a change for many people is finished whatever happens.

import audit
import directory
import directory_settings
import envoy
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/process
import gleam/http.{Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/string
import hub/context.{Context}
import hub/directory_settle
import hub/directory_word
import hub/router
import hub/sign_in_settings_support.{type World, World} as fixture
import hub/stored_directory
import hub/support
import jobs
import people
import pog
import rights
import storage
import wisp/simulate

const issuer = "https://login.example"

/// People of the directory, by their ids there and by their person ids, and the
/// name of a group that is to give them a role in a team.
type Staff {
  Staff(group: String, team: String, users: List(String), people: List(String))
}

fn staff(world: World, count: Int) -> Staff {
  let staff = outside_the_group(world, count)
  let group = directory.NewGroup(staff.group, None, staff.users)
  let assert Ok(_) =
    directory.create_group(directory.postgres(world.database), group)
  staff
}

fn outside_the_group(world: World, count: Int) -> Staff {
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

fn role(staff: Staff) -> String {
  staff.group <> "=" <> staff.team <> ":member"
}

fn save(world: World, staff: Staff) -> Int {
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

fn members(world: World, staff: Staff) -> Int {
  use person <- list.count(staff.people)
  rights.check(
    rights.postgres(world.database),
    person:,
    action: rights.Use,
    scope: staff.team,
  )
  == Ok(Nil)
}

/// Somebody else's transaction on a connection of its own. It goes on when the
/// answer is called, which waits for its end.
fn meanwhile(
  begin: fn(pog.Connection) -> Nil,
  then: fn(pog.Connection) -> Nil,
) -> fn() -> Nil {
  let begun = process.new_subject()
  let ended = process.new_subject()
  process.spawn(fn() {
    use database <- support.with_database
    let done = {
      use transaction <- storage.transaction(database, string.inspect)
      begin(transaction)
      let go = process.new_subject()
      process.send(begun, go)
      let assert Ok(Nil) = process.receive(go, 4000)
      Ok(then(transaction))
    }
    process.send(ended, done)
  })
  let assert Ok(go) = process.receive(begun, 5000)
  fn() {
    process.send(go, Nil)
    assert process.receive(ended, 10_000) == Ok(Ok(Nil))
    Nil
  }
}

fn hold_directory(transaction: pog.Connection) -> Nil {
  let assert Ok(Nil) = directory.lock(directory.postgres(transaction))
  Nil
}

pub fn a_word_without_news_does_not_wait_for_the_directory_test() -> Nil {
  use world <- fixture.world
  let staff = staff(world, 1)
  let assert Ok([user]) =
    directory.users_of(directory.postgres(world.database), ids: staff.users)
  let assert Some(subject) = user.subject
  assert save(world, staff) == 204
  let assert Ok(Some(_)) =
    directory_settings.save(
      world.database,
      directory_settings.settings(
        "oid",
        [role(staff)],
        [staff.group],
        revision(world),
      ),
    )
  let finish = meanwhile(hold_directory, fn(_) { Nil })
  let said = says(Some(subject), subject)
  let answer = process.receive(said, 1000)
  finish()
  assert answer == Ok(Ok(Nil))
}

/// The provider says that the directory calls this subject `claim`.
fn says(
  claim: Option(String),
  subject: String,
) -> process.Subject(Result(Nil, people.Unrecorded)) {
  let said = process.new_subject()
  process.spawn(fn() {
    use database <- support.with_database
    directory_word.seen(
      database,
      stored_directory.current(_, None, Some(issuer)),
      fn(_) { claim },
      subject,
    )
    |> process.send(said, _)
  })
  said
}

fn revision(world: World) -> Int {
  let assert Ok(Some(settings)) = directory_settings.read(world.database)
  settings.revision
}

/// The settings change while a word of the provider waits for the directory: it
/// goes by the new ones.
pub fn a_word_that_waited_goes_by_the_settings_of_now_test() -> Nil {
  use world <- fixture.world
  let staff = staff(world, 1)
  let object = support.fresh("o")
  let copy = directory.postgres(world.database)
  let assert Ok(_) =
    directory.create_user(
      copy,
      directory.NewUser(object, None, "Bob", True),
      subject: None,
    )
  let store = fn(database, allowed, revision) {
    let assert Ok(Some(_)) =
      directory_settings.save(
        database,
        directory_settings.settings("oid", [], allowed, revision),
      )
    Nil
  }
  store(world.database, [], 0)
  let now = revision(world)
  let finish =
    meanwhile(hold_directory, fn(transaction) {
      process.sleep(300)
      store(transaction, [staff.group], now)
    })
  let subject = support.fresh("s")
  let said = says(Some(object), subject)
  process.sleep(200)
  finish()
  assert process.receive(said, 5000) == Ok(Ok(Nil))
  let assert Ok([#(_, person)]) =
    people.find_expected(world.database, issuer:, subjects: [subject])
  assert person.admission == people.Waits
}

/// Both lock the person first and the roles of the company after them.
pub fn somebody_is_shut_out_while_settings_are_saved_test() -> Nil {
  use world <- fixture.world
  let staff = staff(world, 3)
  let assert [_, leaves, _] = staff.people
  let finish =
    meanwhile(
      fn(transaction) {
        let assert Ok(Nil) =
          people.disable(
            people.in_transaction(transaction),
            person_id: leaves,
            by: audit.Installation,
          )
        Nil
      },
      fn(transaction) {
        // Until the save has come to this person.
        process.sleep(700)
        let assert Ok(Nil) =
          rights.remove_person(
            rights.in_transaction(transaction),
            member: leaves,
            by: "installation",
          )
        Nil
      },
    )
  let saved = process.new_subject()
  process.spawn(fn() {
    use database <- support.with_database
    let world =
      World(
        ..world,
        database:,
        context: Context(
          ..world.context,
          database:,
          people: people.postgres(database),
        ),
      )
    process.send(saved, save(world, staff))
  })
  finish()
  assert process.receive(saved, 10_000) == Ok(204)
  assert members(world, staff) == 2
}

/// The hub goes away right after the settings are stored. The job that came with
/// them does the rest, also for more people than one step takes.
pub fn a_change_that_stopped_half_way_is_finished_test() -> Nil {
  use world <- fixture.world
  let staff = staff(world, 130)
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(world.database, fn(_) { Nil })
    let assert Ok(Some(_)) =
      directory_settings.save(
        transaction,
        directory_settings.settings("sub", [role(staff)], [], 0),
      )
    let assert Ok(Nil) = directory_settle.promise(transaction)
    Ok(Nil)
  }
  assert members(world, staff) == 0
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(actor.Started(pid:, ..)) =
    jobs.supervised_as("directory_settle_test", url, [
      directory_settle.worker(world.context),
    ]).start()
  assert eventually(fn() { members(world, staff) == 130 }, 100)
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

/// A directory lists its people while somebody changes them.
pub fn reading_over_scim_waits_for_nobody_test() -> Nil {
  use world <- fixture.world
  let staff = staff(world, 2)
  let assert #(201, body) =
    fixture.send(world, world.admin, Post, "directory-keys", None)
  let key = support.text_of(body, "key")
  let finish = meanwhile(hold_directory, fn(_) { Nil })
  let read = process.new_subject()
  process.spawn(fn() {
    use database <- support.with_database
    let context =
      Context(
        ..world.context,
        database:,
        people: people.postgres(database),
        record: fn(_) { Ok(Nil) },
      )
    list.map(
      ["Users?count=1", "Groups?count=1", "Users/" <> first(staff)],
      fn(path) {
        let answer =
          simulate.request(Get, "/scim/v2/" <> path)
          |> simulate.header("authorization", "Bearer " <> key)
          |> router.handle(context)
        #(answer.status, simulate.read_body(answer))
      },
    )
    |> process.send(read, _)
  })
  let answers = process.receive(read, 2000)
  finish()
  let assert Ok([#(200, users), #(200, groups), #(200, _)]) = answers
  assert string.contains(users, "\"itemsPerPage\":1")
  assert string.contains(groups, "\"itemsPerPage\":1")
}

fn first(staff: Staff) -> String {
  let assert [id, ..] = staff.users
  id
}

/// A group of more people than one step takes: its members get the role at once,
/// and lose it when they leave.
/// Each of these changes leaves a job for what a stop would leave.
pub fn a_large_group_is_followed_at_once_test() -> Nil {
  use world <- fixture.world
  let before = jobs_left(world)
  let staff = outside_the_group(world, 130)
  assert save(world, staff) == 204
  let assert #(201, body) =
    fixture.send(world, world.admin, Post, "directory-keys", None)
  let key = support.text_of(body, "key")
  let send = fn(method, path, users) {
    let members =
      json.array(users, fn(id) { json.object([#("value", json.string(id))]) })
    let answer =
      simulate.request(method, "/scim/v2/" <> path)
      |> simulate.string_body(
        json.object([
          #("displayName", json.string(staff.group)),
          #("members", members),
        ])
        |> json.to_string,
      )
      |> simulate.header("authorization", "Bearer " <> key)
      |> router.handle(world.context)
    assert answer.status < 300
    support.text_of(simulate.read_body(answer), "id")
  }
  let group = send(Post, "Groups", staff.users)
  assert members(world, staff) == 130
  let _ = send(Put, "Groups/" <> group, list.take(staff.users, 2))
  assert members(world, staff) == 2
  assert jobs_left(world) == before + 3
}

fn jobs_left(world: World) -> Int {
  let assert Ok(pog.Returned(rows: [count], ..)) =
    pog.query(
      "select count(*) from jobs.oban_jobs where queue = 'directory_settle'",
    )
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(world.database)
  count
}
