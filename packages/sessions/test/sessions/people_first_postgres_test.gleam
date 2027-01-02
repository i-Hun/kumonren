//// What a person asks is taken before the work that the hub starts by itself,
//// and the automated work of one person has a limit of its own.

import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/result
import pog
import session_queue
import sessions
import sessions/people_first/sql as clock
import sessions/support
import storage

const later = "2999-01-01T00:00:00Z"

type Queue {
  Queue(database: pog.Connection, turns: sessions.TurnStore)
}

fn empty(limit: Int, run: fn(Queue) -> Nil) -> Nil {
  use _, _, database <- support.with_turns
  run(Queue(database, sessions.postgres_turns_limited(database, limit)))
}

/// A card or a schedule of this person, on a disk of its own.
fn automated(queue: Queue, person: String) -> String {
  let session = support.fresh("automated")
  opened(queue, session, True, fn(transaction) {
    session_queue.keep_person(transaction, session, person)
  })
}

/// A message that somebody typed into a new conversation.
fn typed(queue: Queue) -> String {
  opened(queue, support.fresh("typed"), False, fn(_) { Ok(Nil) })
}

fn opened(
  queue: Queue,
  session: String,
  automated: Bool,
  prepare: fn(pog.Connection) -> Result(Nil, storage.Failure),
) -> String {
  let turn = support.fresh("turn")
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(queue.database, fn(_) { Nil })
    let #(messages, turns) = sessions.in_transaction(transaction, automated)
    let disk = support.fresh("disk")
    let assert Ok(receipt) =
      sessions.accept_message(
        messages,
        session_id: session,
        request_key: support.fresh("key"),
        text: "go",
        sandbox_name: disk,
      )
    let assert Ok(Nil) = prepare(transaction)
    let assert Ok(sessions.Opened(_)) =
      sessions.open_turn(
        turns,
        turn_id: turn,
        session_id: session,
        message_sequence: receipt.sequence,
      )
    Ok(Nil)
  }
  turn
}

fn claim(turns: sessions.TurnStore) -> String {
  case
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.with_sandboxes,
    )
  {
    Ok(sessions.Claimed(turn_id:, ..)) -> turn_id
    Ok(sessions.NothingToClaim) -> "nothing"
    Error(_) -> "refused"
  }
}

fn finish(queue: Queue, turn: String, claim_number: Int) -> Nil {
  assert sessions.fail_turn(queue.turns, turn, claim_number, "over")
    == Ok(sessions.TurnFailed)
  Nil
}

fn waits(queue: Queue, turn: String) -> Nil {
  let assert Ok(Nil) =
    pog.transaction(queue.database, fn(transaction) {
      sessions.wait_claim(transaction, turn, 1, Some(later))
    })
  Nil
}

/// An older hub still opens turns while its replacement starts serving.
fn legacy(
  queue: Queue,
  automated: Bool,
  prepare: fn(pog.Connection, String) -> Result(Nil, storage.Failure),
) -> String {
  let session = support.fresh("legacy")
  let turn = support.fresh("turn")
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(queue.database, fn(_) { Nil })
    let #(messages, _) = sessions.in_transaction(transaction, automated)
    let sequence =
      support.message_in(messages, session, support.fresh("disk"), "go")
    let assert Ok(Nil) = prepare(transaction, session)
    let assert Ok(_) = clock.legacy_turn(transaction, turn, session, sequence)
    Ok(Nil)
  }
  turn
}

pub fn an_old_hubs_automated_turns_never_take_the_people_reserve_test() -> Nil {
  use queue <- empty(1)
  let people = session_queue.for_people(queue.turns)
  let unknown = legacy(queue, True, fn(_, _) { Ok(Nil) })
  let ada = fn(db, session) { session_queue.keep_person(db, session, "ada") }
  let owned = legacy(queue, True, ada)
  let question = legacy(queue, False, ada)
  assert claim(queue.turns) == question
  assert claim(people) == "nothing"
  assert claim(queue.turns) == unknown
  assert claim(queue.turns) == owned
  let card = automated(queue, "ada")
  assert claim(queue.turns) == "nothing"
  finish(queue, owned, 1)
  assert claim(queue.turns) == card
}

pub fn an_old_hubs_part_inherits_the_leads_place_and_limit_test() -> Nil {
  use queue <- empty(1)
  let lead = automated(queue, "ada")
  assert claim(queue.turns) == lead
  let card = automated(queue, "ada")
  let part =
    legacy(queue, True, fn(db, session) {
      session_queue.follow_lead(db, session, lead)
    })
  assert claim(queue.turns) == "nothing"
  waits(queue, lead)
  assert claim(queue.turns) == part
  finish(queue, part, 1)
  assert claim(queue.turns) == card
}

pub fn a_typed_message_goes_before_cards_that_wait_longer_test() -> Nil {
  use queue <- empty(10)
  let first = automated(queue, "ada")
  let second = automated(queue, "ada")
  let question = typed(queue)
  let next = typed(queue)
  assert claim(queue.turns) == question
  assert claim(queue.turns) == next
  assert claim(queue.turns) == first
  assert claim(queue.turns) == second
}

/// A day later it is as old as what people ask now, and the queue is in order.
pub fn automated_work_does_not_wait_for_ever_test() -> Nil {
  use queue <- empty(10)
  let card = automated(queue, "ada")
  let assert Ok(_) = clock.a_day_passes(queue.database, card)
  let question = typed(queue)
  assert claim(queue.turns) == card
  assert claim(queue.turns) == question
}

pub fn a_store_for_people_gives_only_what_somebody_typed_test() -> Nil {
  use queue <- empty(10)
  let people = session_queue.for_people(queue.turns)
  let card = automated(queue, "ada")
  assert claim(people) == "nothing"
  let question = typed(queue)
  assert claim(people) == question
  assert claim(people) == "nothing"
  assert claim(queue.turns) == card
}

pub fn the_cards_of_one_person_leave_room_for_others_test() -> Nil {
  use queue <- empty(3)
  let cards = list.map(list.repeat(Nil, 5), fn(_) { automated(queue, "ada") })
  let assert [first, second, third, fourth, fifth] = cards
  assert claim(queue.turns) == first
  assert claim(queue.turns) == second
  assert claim(queue.turns) == third
  assert claim(queue.turns) == "nothing"
  assert blocked(queue, 3) == 2
  // Neither another person nor the same one with a question waits behind them.
  let other = automated(queue, "bob")
  let question = typed(queue)
  assert claim(queue.turns) == question
  assert claim(queue.turns) == other
  assert claim(queue.turns) == "nothing"
  finish(queue, second, 1)
  assert claim(queue.turns) == fourth
  assert claim(queue.turns) == "nothing"
  finish(queue, first, 1)
  assert claim(queue.turns) == fifth
}

fn blocked(queue: Queue, limit: Int) -> Int {
  let assert Ok(load) =
    sessions.load(queue.database, sessions.with_sandboxes, limit)
  load.blocked
}

/// Each lead gives up its place while it waits, so its parts can run. It comes
/// back whatever the others do meanwhile, before new automated work.
pub fn leads_that_wait_for_their_parts_do_not_block_them_test() -> Nil {
  use queue <- empty(2)
  let leads = [automated(queue, "ada"), automated(queue, "ada")]
  assert [claim(queue.turns), claim(queue.turns)] == leads
  let assert [lead, other] = leads
  let parts = [automated(queue, "ada"), automated(queue, "ada")]
  let more = automated(queue, "ada")
  assert claim(queue.turns) == "nothing"
  list.each(leads, waits(queue, _))
  assert [claim(queue.turns), claim(queue.turns)] == parts
  assert claim(queue.turns) == "nothing"
  // One lead gets its answer while both places are taken.
  wakes(queue, lead)
  assert claim(queue.turns) == lead
  let assert [part, last] = parts
  finish(queue, part, 1)
  finish(queue, lead, 2)
  wakes(queue, other)
  assert claim(queue.turns) == other
  assert claim(queue.turns) == "nothing"
  finish(queue, last, 1)
  assert claim(queue.turns) == more
}

fn wakes(queue: Queue, turn: String) -> Nil {
  let assert Ok(Nil) =
    pog.transaction(queue.database, fn(transaction) {
      let assert Ok(found) = clock.session_of(transaction, turn)
      let assert [row] = found.rows
      sessions.wake_turn(transaction, row.session_id, turn)
    })
  Nil
}

/// A part of split work, in a conversation of its own.
fn part_of(queue: Queue, lead: String) -> String {
  let session = support.fresh("part")
  opened(queue, session, True, fn(transaction) {
    session_queue.follow_lead(transaction, session, lead)
  })
}

/// A lead that waits freed its own place. Its part gets that before the cards
/// that came later, or the lead would wait for all of them.
pub fn a_part_stands_where_its_lead_stood_test() -> Nil {
  use queue <- empty(1)
  let lead = automated(queue, "ada")
  let card = automated(queue, "ada")
  assert claim(queue.turns) == lead
  let part = part_of(queue, lead)
  waits(queue, lead)
  let question = typed(queue)
  assert claim(queue.turns) == question
  assert claim(queue.turns) == part
  assert claim(queue.turns) == "nothing"
  finish(queue, part, 1)
  wakes(queue, lead)
  assert claim(queue.turns) == lead
  finish(queue, lead, 2)
  assert claim(queue.turns) == card
}

/// Two engines compete for the one place the lead gave up. Either part can
/// win, but the lead must be able to come back while that part is still busy.
pub fn a_lead_can_resume_while_its_parts_compete_for_one_place_test() -> Nil {
  use queue <- empty(1)
  let lead = automated(queue, "ada")
  assert claim(queue.turns) == lead
  let parts = [part_of(queue, lead), part_of(queue, lead)]
  waits(queue, lead)

  let winner = race_for_one(queue)
  assert list.contains(parts, winner)
  let assert [other] = list.filter(parts, fn(part) { part != winner })
  assert claim(queue.turns) == "nothing"

  let card = automated(queue, "ada")
  wakes(queue, lead)
  assert blocked(queue, 1) == 2
  assert race_for_one(queue) == lead
  finish(queue, winner, 1)
  assert claim(queue.turns) == "nothing"
  finish(queue, lead, 2)
  assert claim(queue.turns) == other
  finish(queue, other, 1)
  assert claim(queue.turns) == card
}

fn race_for_one(queue: Queue) -> String {
  let engines = list.repeat(fn() { claim(queue.turns) }, 2)
  let results = support.at_once(engines)
  let assert [winner] = list.filter(results, fn(turn) { turn != "nothing" })
  winner
}

/// The cards of a person do not hold up what they ask, and neither its parts.
pub fn the_parts_of_a_question_do_not_wait_for_cards_test() -> Nil {
  use queue <- empty(1)
  let card = automated(queue, "ada")
  assert claim(queue.turns) == card
  let _ = automated(queue, "ada")
  let question = typed(queue)
  assert claim(queue.turns) == question
  let parts = [part_of(queue, question), part_of(queue, question)]
  waits(queue, question)
  assert [claim(queue.turns), claim(queue.turns)] == parts
  let assert [first, _] = parts
  // A part that splits its work again passes the same on.
  let deeper = part_of(queue, first)
  // None of them takes the workers that are kept for people.
  assert claim(session_queue.for_people(queue.turns)) == "nothing"
  assert claim(queue.turns) == deeper
  assert claim(queue.turns) == "nothing"
}

/// A lost engine gives its turn back, and the limit does not keep it waiting.
pub fn a_turn_of_a_lost_engine_goes_on_over_the_limit_test() -> Nil {
  use queue <- empty(1)
  let first = automated(queue, "ada")
  assert sessions.claim_turn(queue.turns, "lost", 1, sessions.with_sandboxes)
    |> result.is_ok
  process.sleep(1100)
  let second = automated(queue, "ada")
  assert claim(queue.turns) == first
  assert claim(queue.turns) == "nothing"
  finish(queue, first, 2)
  assert claim(queue.turns) == second
}

/// Engines of several hubs ask at the same moment, and all of them see the free
/// places. Several rounds, because the turns of a race differ.
pub fn the_limit_holds_when_many_engines_ask_at_once_test() -> Nil {
  use queue <- empty(4)
  use round <- list.each(support.ids("ada", 10))
  let cards = list.map(list.repeat(Nil, 12), fn(_) { automated(queue, round) })
  let engines = list.repeat(fn() { claim(queue.turns) }, 12)
  let ours = list.filter(_, list.contains(cards, _))
  let taken = ours(support.at_once(engines))
  assert list.length(taken) <= 4
  // An engine that came too late found nothing, so ask for the rest in a row.
  let after = ours(list.map(engines, fn(ask) { ask() }))
  assert list.length(taken) + list.length(after) == 4
}
