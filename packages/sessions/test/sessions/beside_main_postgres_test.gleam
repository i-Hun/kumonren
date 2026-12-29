//// While one conversation works on the disk of a person, a new one does not wait
//// for it: its turn gets a sandbox of its own. Files on the disk and the number
//// of such turns are the two reasons to wait.

import gleam/list
import gleam/option.{Some}
import pog
import sessions
import sessions/domain
import sessions/support

const later = "2999-01-01T00:00:00Z"

type Person {
  Person(
    database: pog.Connection,
    turns: sessions.TurnStore,
    messages: sessions.MessageStore,
    disk: String,
  )
}

/// A person whose first conversation is at work on their disk. Its turn comes
/// second.
fn at_work(run: fn(Person, String, String) -> Nil) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let person = Person(database:, turns:, messages:, disk: support.fresh("disk"))
  let session = support.fresh("first")
  let turn = ask(person, session)
  assert claim(person) == on_disk(person, session, turn, 1)
  run(person, session, turn)
}

fn ask(person: Person, session: String) -> String {
  let Person(turns:, messages:, disk:, ..) = person
  let sequence = support.message_in(messages, session, disk, "go")
  support.open_turn(turns, session, sequence)
}

fn claim(person: Person) -> Result(sessions.Claim, sessions.Refusal) {
  sessions.claim_turn(
    person.turns,
    support.fresh("claim"),
    3600,
    domain.WithSandboxes,
  )
}

fn on_disk(
  person: Person,
  session: String,
  turn: String,
  number: Int,
) -> Result(sessions.Claim, sessions.Refusal) {
  Ok(sessions.Claimed(turn, session, "go", number, person.disk))
}

fn beside(
  session: String,
  turn: String,
  number: Int,
) -> Result(sessions.Claim, sessions.Refusal) {
  let name = sessions.sandbox_operations.turn_name(turn)
  Ok(sessions.Claimed(turn, session, "go", number, name))
}

fn fail(person: Person, turn: String, number: Int) -> Nil {
  assert sessions.fail_turn(person.turns, turn, number, "over")
    == Ok(sessions.TurnFailed)
  Nil
}

fn wait_until(person: Person, turn: String, time: String) -> Nil {
  let assert Ok(Nil) =
    pog.transaction(person.database, fn(transaction) {
      sessions.wait_claim(transaction, turn, 1, Some(time))
    })
  Nil
}

fn answer(person: Person, session: String, turn: String) -> Nil {
  let assert Ok(Nil) =
    pog.transaction(person.database, fn(transaction) {
      sessions.wake_turn(transaction, session, turn)
    })
  Nil
}

fn run_a_command(person: Person, session: String, turn: String) -> Nil {
  let id = support.operation()
  let admitted =
    sessions.sandbox_operations.admit(
      person.database,
      id,
      person.disk,
      "command",
      turn,
      session,
      1,
      fn(_, _) { Ok(Nil) },
    )
  assert admitted == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(person.database, id)
    == Ok(sessions.operation_changed)
  Nil
}

fn sandboxes_to_remove(person: Person) -> List(String) {
  let assert Ok(ended) = sessions.sandbox_operations.ended(person.database)
  list.map(ended, fn(sandbox) { sandbox.turn_id })
}

pub fn a_new_conversation_does_not_wait_for_the_busy_disk_test() -> Nil {
  use person, _, first <- at_work
  let session = support.fresh("second")
  let second = ask(person, session)
  assert claim(person) == beside(session, second, 1)
  fail(person, second, 1)
  assert list.contains(sandboxes_to_remove(person), second)
  // The disk is free again, so the next turn works there.
  fail(person, first, 1)
  assert !list.contains(sandboxes_to_remove(person), first)
  let third = ask(person, session)
  assert claim(person) == on_disk(person, session, third, 1)
}

pub fn one_person_has_ten_conversations_at_once_test() -> Nil {
  use person, _, _ <- at_work
  let nine =
    list.map(support.ids("more", 9), fn(session) {
      #(session, ask(person, session))
    })
  list.each(nine, fn(asked) {
    assert claim(person) == beside(asked.0, asked.1, 1)
  })
  let d = support.fresh("eleventh")
  let eleventh = ask(person, d)
  assert claim(person) == Ok(sessions.NothingToClaim)

  // Neither another person nor a team waits behind it.
  let other = Person(..person, disk: support.fresh("disk"))
  let e = support.fresh("other")
  let turn = ask(other, e)
  assert claim(person) == on_disk(other, e, turn, 1)
  let team = Person(..person, disk: sessions.per_turn_sandbox)
  let f = support.fresh("team")
  let turn = ask(team, f)
  assert claim(person) == beside(f, turn, 1)

  assert claim(person) == Ok(sessions.NothingToClaim)
  let assert [#(_, second), ..] = nine
  fail(person, second, 1)
  assert claim(person) == beside(d, eleventh, 1)
}

fn limited(person: Person, turns_per_person: Int) -> Person {
  let turns = sessions.postgres_turns_limited(person.database, turns_per_person)
  Person(..person, turns:)
}

pub fn the_installation_sets_the_number_test() -> Nil {
  use person, _, first <- at_work
  let #(b, c) = #(support.fresh("second"), support.fresh("third"))
  let second = ask(person, b)
  let third = ask(person, c)
  assert claim(limited(person, 1)) == Ok(sessions.NothingToClaim)
  assert claim(limited(person, 2)) == beside(b, second, 1)
  assert claim(limited(person, 2)) == Ok(sessions.NothingToClaim)
  // With one turn at a time each of them still gets the disk.
  fail(person, first, 1)
  assert claim(limited(person, 1)) == on_disk(person, c, third, 1)
}

pub fn a_conversation_with_files_on_the_disk_waits_for_it_test() -> Nil {
  use person, a, first <- at_work
  run_a_command(person, a, first)
  fail(person, first, 1)
  let b = support.fresh("second")
  let second = ask(person, b)
  assert claim(person) == on_disk(person, b, second, 1)

  let next = ask(person, a)
  assert claim(person) == Ok(sessions.NothingToClaim)
  let c = support.fresh("third")
  let third = ask(person, c)
  assert claim(person) == beside(c, third, 1)
  fail(person, second, 1)
  assert claim(person) == on_disk(person, a, next, 1)
}

pub fn a_turn_that_waits_for_its_person_gives_up_its_place_test() -> Nil {
  use person, _, first <- at_work
  let person = limited(person, 3)
  let #(b, c, d) = #(
    support.fresh("second"),
    support.fresh("third"),
    support.fresh("fourth"),
  )
  let second = ask(person, b)
  assert claim(person) == beside(b, second, 1)
  let third = ask(person, c)
  assert claim(person) == beside(c, third, 1)
  wait_until(person, second, later)
  let fourth = ask(person, d)
  assert claim(person) == beside(d, fourth, 1)

  answer(person, b, second)
  assert claim(person) == Ok(sessions.NothingToClaim)
  // It comes back to its own files, though the disk is free by now.
  fail(person, first, 1)
  fail(person, third, 1)
  assert claim(person) == beside(b, second, 2)
}

pub fn a_turn_that_began_on_the_disk_never_leaves_it_test() -> Nil {
  use person, a, first <- at_work
  wait_until(person, first, later)
  let b = support.fresh("second")
  let second = ask(person, b)
  assert claim(person) == on_disk(person, b, second, 1)
  answer(person, a, first)
  assert claim(person) == Ok(sessions.NothingToClaim)
  fail(person, second, 1)
  assert claim(person) == on_disk(person, a, first, 2)
}

fn is_claimed(answer: Result(sessions.Claim, sessions.Refusal)) -> Bool {
  case answer {
    Ok(sessions.Claimed(..)) -> True
    Ok(sessions.NothingToClaim) | Error(_) -> False
  }
}

/// Engines of several hubs ask at the same moment, and all of them see the free
/// places.
pub fn the_number_holds_when_many_engines_ask_at_once_test() -> Nil {
  use person, _, _ <- at_work
  list.each(support.ids("rival", 16), ask(person, _))
  let engines = list.repeat(fn() { claim(person) }, 16)
  let at_once = list.count(support.at_once(engines), is_claimed)
  assert at_once <= 9
  // An engine that came too late found nothing, so ask for the rest in a row.
  let after = list.count(list.map(engines, fn(ask) { ask() }), is_claimed)
  assert at_once + after == 9
}

/// A second attempt of a task must find the files of the first, so it waits.
pub fn nobody_works_beside_the_disk_of_a_task_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let disk = sessions.sandbox_operations.task_disk_name(support.fresh("task"))
  let person = Person(database:, turns:, messages:, disk:)
  let first = support.fresh("first")
  let turn = ask(person, first)
  assert claim(person) == on_disk(person, first, turn, 1)
  let _ = ask(person, support.fresh("second"))
  assert claim(person) == Ok(sessions.NothingToClaim)
}
