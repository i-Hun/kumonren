import delegation
import delegation/legacy/sql
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Each test would keep its connections, and PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

fn new(turn: String, wait_seconds: Int) -> delegation.New {
  delegation.New(
    lead_turn_id: turn,
    call_id: "first",
    lead_session_id: "lead-" <> turn,
    background: False,
    person: "ann",
    team: "sales",
    digest: "digest",
    lead_agent: "",
    lead_model: "original",
    wait_seconds:,
  )
}

fn parts(turn: String, call: String, count: Int) -> List(delegation.Part) {
  use _, position <- list.index_map(list.repeat(Nil, count))
  let task_id = delegation.task_id(turn, call, position)
  delegation.Part(
    position:,
    task_id:,
    session_id: "session-" <> task_id,
    title: "Part " <> int.to_string(position),
    instructions: "Research " <> int.to_string(position),
    agent: "team/researcher",
  )
}

fn added(database: pog.Connection, turn: String) -> delegation.Split {
  let assert Ok(split) =
    delegation.add(database, new(turn, 600), parts(turn, "first", 2))
  split
}

pub fn only_writers_that_reserve_turns_record_initial_ids_test() -> Nil {
  use db <- with_db
  let turn = fresh("lead")
  let assert [first, second, old] = parts(turn, "first", 3)
  let assert Ok(_) = delegation.add(db, new(turn, 600), [first, second])
  let assert Ok(Some(one)) = delegation.initial(db, first.session_id)
  let assert Ok(Some(two)) = delegation.initial(db, second.session_id)
  assert one != two
  let assert Ok(_) =
    sql.add_part(db, turn, "first", old.position, old.task_id, old.session_id)
  let assert Ok(Some(_)) = delegation.of_part(db, old.session_id)
  assert delegation.initial(db, old.session_id) == Ok(None)
}

pub fn only_an_explicit_successor_reopens_a_closed_group_test() -> Nil {
  use db <- with_db
  let turn = fresh("lead")
  let work = parts(turn, "first", 2)
  let assert [part, other] = work
  let assert Ok(split) =
    delegation.add(db, delegation.New(..new(turn, 600), background: True), work)
  assert delegation.close(db, turn, "first") == Ok(Nil)
  let assert Ok(Some(first)) = delegation.initial(db, part.session_id)
  let next = fresh("next")
  assert delegation.advance(db, part.task_id, first, next) == Ok(True)
  assert delegation.advance(db, part.task_id, first, fresh("stale"))
    == Ok(False)
  assert delegation.current(db, part.session_id) == Ok(Some(next))
  assert delegation.current(db, other.session_id) == Ok(None)
  assert delegation.close_seen(db, turn, "first", split.generation) == Ok(Nil)
  let assert Ok([again]) = delegation.background(db, turn)
  assert again.deadline == split.deadline
  assert delegation.close_seen(db, turn, "first", again.generation) == Ok(Nil)
}

pub fn the_leads_of_a_part_go_up_to_the_first_conversation_test() -> Nil {
  use db <- with_db
  let turn = fresh("lead")
  let split = added(db, turn)
  let assert [part, _] = split.parts
  let below = fresh("below")
  let assert Ok(nested) =
    delegation.add(
      db,
      delegation.New(..new(below, 600), lead_session_id: part.session_id),
      parts(below, "first", 1),
    )
  assert delegation.close(db, turn, "first") == Ok(Nil)
  let assert [last] = nested.parts
  let assert Ok(found) =
    delegation.leads(db, [part.task_id, last.session_id, "nobody"])
  assert dict.size(found) == 2
  assert dict.get(found, part.task_id) == Ok(["lead-" <> turn])
  let assert Ok(above) = dict.get(found, last.session_id)
  assert list.sort(above, string.compare)
    == list.sort([part.session_id, "lead-" <> turn], string.compare)
}

pub fn a_consultation_keeps_its_first_question_and_deadline_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let id = delegation.consultation_id(turn, "call")
  let target = "team/sales/reviewer"
  let open = fn(digest, seconds) {
    delegation.consult(database, turn, id, digest, seconds, target)
  }
  assert open("first", 60) == Ok(delegation.NewQuestion)
  assert open("first", 0) == Ok(delegation.Pending)
  assert open("other", 60) == Ok(delegation.Conflict)
  assert delegation.answered(database, turn, id, "other") == Ok(False)
  assert delegation.answered(database, turn, id, "first") == Ok(True)
  assert delegation.answered(database, turn, id, "first") == Ok(False)
  assert open("first", 60) == Ok(delegation.Answered)
  assert delegation.consulted(database, turn, id) == Ok(True)
  assert delegation.consulted(database, "another", id) == Ok(False)
  let late = delegation.consultation_id(turn, "next")
  let assert Ok(_) = delegation.consult(database, turn, late, "late", 0, target)
  assert delegation.consult(database, turn, late, "late", 60, target)
    == Ok(delegation.Expired)
  assert delegation.answered(database, turn, late, "late") == Ok(False)
}

pub fn concurrent_asks_create_only_one_receipt_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let id = delegation.consultation_id(turn, "call")
  let results = process.new_subject()
  list.each(["a", "b"], fn(digest) {
    let _ =
      process.spawn(fn() {
        let result =
          delegation.consult(
            database,
            turn,
            id,
            digest,
            60,
            "team/sales/reviewer",
          )
        process.send(results, result)
      })
    Nil
  })
  let assert Ok(Ok(one)) = process.receive(results, 5000)
  let assert Ok(Ok(two)) = process.receive(results, 5000)
  assert list.contains([one, two], delegation.NewQuestion)
  assert list.contains([one, two], delegation.Conflict)
}

pub fn empty_work_cannot_create_a_split_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let assert Error(delegation.Invalid(_)) =
    delegation.add(database, new(turn, 600), [])
  assert delegation.find(database, turn, "first") == Ok(None)
}

pub fn a_call_splits_once_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let split = added(database, turn)
  let work = parts(turn, "first", 2)
  assert split.parts == work
  assert !split.closed
  assert !split.expired
  // A repeat keeps both the deadline and the originating model.
  assert split.lead_model == Some("original")
  let retry = delegation.New(..new(turn, 6000), lead_model: "later")
  assert delegation.add(database, retry, work) == Ok(split)
  let other = delegation.New(..new(turn, 600), digest: "other")
  assert delegation.add(database, other, work) == Error(delegation.OtherSplit)
  let changed = delegation.New(..new(turn, 600), background: True)
  assert delegation.add(database, changed, work) == Error(delegation.OtherSplit)
  assert delegation.find(database, turn, "first") == Ok(Some(split))
}

pub fn equal_work_on_distinct_calls_is_independent_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let first = added(database, turn)
  let next = delegation.New(..new(turn, 600), call_id: "again")
  let other = parts(turn, "again", 2)
  let assert Ok(second) = delegation.add(database, next, other)
  assert second.parts == other
  assert second.parts != first.parts
  let assert [part, _] = second.parts
  assert delegation.of_part(database, part.session_id) == Ok(Some(second))
  assert delegation.close(database, turn, "first") == Ok(Nil)
  assert delegation.find(database, turn, "again") == Ok(Some(second))
  let assert Ok(open) = delegation.open(database)
  assert list.filter(open, fn(split) { split.lead_turn_id == turn }) == [second]
}

pub fn only_blocking_calls_hold_the_lead_but_all_reserve_answers_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let assert Ok(one) =
    delegation.add(database, new(turn, 600), parts(turn, "first", 1))
  let other =
    delegation.New(..new(turn, 300), call_id: "many", background: True)
  let work = parts(turn, "many", 5)
  let assert Ok(many) = delegation.add(database, other, work)
  assert many.background
  assert many.parts == work
  assert delegation.background(database, turn) == Ok([many])
  assert delegation.background(database, fresh("other")) == Ok([])
  assert delegation.open_deadline(database, turn) == Ok(Some(one.deadline))
  assert delegation.open_parts(database, turn) == Ok(6)
  let assert Ok(open) = delegation.open(database)
  assert list.filter(open, fn(split) { split.lead_turn_id == turn })
    == [many, one]
  assert delegation.close(database, turn, "first") == Ok(Nil)
  assert delegation.open_deadline(database, turn) == Ok(None)
  assert delegation.open_parts(database, turn) == Ok(5)
  assert delegation.close(database, turn, "many") == Ok(Nil)
  assert delegation.open_parts(database, turn) == Ok(0)
  assert delegation.background(database, turn) == Ok([])
}

pub fn an_early_backlog_cannot_hide_a_later_call_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  // Keep the backlog private to the test, and roll it back afterwards.
  let rollback =
    storage.long_transaction(database, Some, fn(transaction) {
      int.range(0, 201, Nil, fn(_, index) {
        let call_id = int.to_string(index)
        let call = delegation.New(..new(turn, 600 + index), call_id:)
        let work = parts(turn, call_id, 1)
        let assert Ok(_) = delegation.add(transaction, call, work)
        Nil
      })
      let assert Ok(open) = delegation.open(transaction)
      let ours = list.filter(open, fn(split) { split.lead_turn_id == turn })
      let assert Ok(last) = list.last(ours)
      assert last.call_id == "200"
      assert list.length(ours) == 201
      Error(None)
    })
  assert rollback == Error(None)
}

pub fn of_two_splits_at_the_same_time_one_wins_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let results = process.new_subject()
  list.each(["first", "second"], fn(digest) {
    let _ =
      process.spawn(fn() {
        let new = delegation.New(..new(turn, 600), digest:)
        process.send(
          results,
          delegation.add(database, new, parts(turn, "first", 2)),
        )
      })
    Nil
  })
  let assert Ok(one) = process.receive(results, 5000)
  let assert Ok(two) = process.receive(results, 5000)
  let assert [Ok(split)] =
    list.filter([one, two], fn(response) {
      response != Error(delegation.OtherSplit)
    })
  assert delegation.find(database, turn, "first") == Ok(Some(split))
}

pub fn concurrent_retries_and_a_distinct_call_get_their_own_work_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let results = process.new_subject()
  list.each(["first", "again", "first", "again"], fn(call_id) {
    let _ =
      process.spawn(fn() {
        let new = delegation.New(..new(turn, 600), call_id:)
        let work = parts(turn, call_id, 2)
        process.send(results, #(call_id, delegation.add(database, new, work)))
      })
    Nil
  })
  list.each([1, 2, 3, 4], fn(_) {
    let assert Ok(#(call_id, Ok(split))) = process.receive(results, 5000)
    assert split.parts == parts(turn, call_id, 2)
    assert delegation.find(database, turn, call_id) == Ok(Some(split))
  })
  assert delegation.open_parts(database, turn) == Ok(4)
}

fn legacy(database: pog.Connection, turn: String) -> delegation.Split {
  let old = delegation.New(..new(turn, 600), call_id: "")
  let work =
    list.map(parts(turn, "", 2), fn(part) {
      delegation.Part(
        ..part,
        task_id: fresh("old-task"),
        instructions: "",
        agent: "",
      )
    })
  let assert Ok(split) = delegation.add(database, old, work)
  split
}

pub fn only_a_matching_held_replay_binds_the_legacy_parts_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let old = legacy(database, turn)
  assert delegation.bind_legacy(database, turn, "other", "wrong") == Ok(Nil)
  assert delegation.find(database, turn, "") == Ok(Some(old))
  assert delegation.bind_legacy(database, turn, "held", old.digest) == Ok(Nil)
  let bound = delegation.Split(..old, call_id: "held")
  assert delegation.find(database, turn, "") == Ok(None)
  assert delegation.find(database, turn, "held") == Ok(Some(bound))
  list.each(old.parts, fn(part) {
    assert delegation.of_part(database, part.session_id) == Ok(Some(bound))
  })
  assert delegation.bind_legacy(database, turn, "again", old.digest) == Ok(Nil)
  assert delegation.find(database, turn, "again") == Ok(None)
  let retry = delegation.New(..new(turn, 600), call_id: "held")
  assert delegation.add(database, retry, parts(turn, "held", 2)) == Ok(bound)
}

pub fn a_closed_legacy_call_cannot_claim_a_new_call_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let old = legacy(database, turn)
  assert delegation.close(database, turn, "") == Ok(Nil)
  assert delegation.bind_legacy(database, turn, "new", old.digest) == Ok(Nil)
  assert delegation.find(database, turn, "new") == Ok(None)
  let assert Ok(Some(closed)) = delegation.find(database, turn, "")
  assert closed.closed
  assert closed.parts == old.parts
}

pub fn erasure_removes_work_but_keeps_links_across_calls_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let first = added(database, turn)
  let other = delegation.New(..new(turn, 600), call_id: "again")
  let assert Ok(second) =
    delegation.add(database, other, parts(turn, "again", 1))
  let leads = [first.lead_session_id]
  let assert Ok(found) = delegation.parts_of(database, leads)
  let all = list.append(first.parts, second.parts)
  let expected = list.map(all, fn(part) { #(part.task_id, part.session_id) })
  assert list.length(found) == list.length(expected)
  assert list.all(expected, fn(link) { list.contains(found, link) })
  let assert [part, sibling] = first.parts
  assert delegation.erase_titles(database, [part.session_id]) == Ok(Nil)
  let assert Ok(Some(erased)) = delegation.of_part(database, part.session_id)
  assert erased.parts == [blank(part), sibling]
  assert delegation.find(database, turn, "again") == Ok(Some(second))
  assert delegation.erase_titles(database, leads) == Ok(Nil)
  list.each([first, second], fn(split) {
    let cleared = delegation.Split(..split, parts: list.map(split.parts, blank))
    assert delegation.find(database, turn, split.call_id) == Ok(Some(cleared))
  })
}

fn links(parts: List(delegation.Part)) -> List(#(String, String)) {
  list.map(parts, fn(part) { #(part.task_id, part.session_id) })
  |> list.sort(fn(one, other) { string.compare(one.0, other.0) })
}

fn below(
  database: pog.Connection,
  session_id: String,
) -> List(#(String, String)) {
  let assert Ok(found) = delegation.parts_of(database, [session_id])
  list.sort(found, fn(one, other) { string.compare(one.0, other.0) })
}

pub fn the_parts_of_a_conversation_reach_down_to_the_last_level_test() -> Nil {
  use database <- with_db
  let split_of = fn(lead_session_id) {
    let turn = fresh("turn")
    let new = delegation.New(..new(turn, 600), lead_session_id:)
    let assert Ok(split) =
      delegation.add(database, new, parts(turn, "first", 2))
    assert delegation.close(database, turn, "first") == Ok(Nil)
    split.parts
  }
  let root = fresh("root")
  let assert [first, second] = split_of(root)
  let assert [nested, other] = split_of(second.session_id)
  let deepest = split_of(nested.session_id)
  let _unrelated = split_of(fresh("elsewhere"))
  assert below(database, root)
    == links([first, second, nested, other, ..deepest])
  assert below(database, second.session_id) == links([nested, other, ..deepest])
  assert below(database, first.session_id) == []
}

pub fn a_circle_of_splits_ends_test() -> Nil {
  use database <- with_db
  let one = fresh("one")
  let two = fresh("two")
  let lead = fn(lead_session_id, session_id) {
    let turn = fresh("turn")
    let new = delegation.New(..new(turn, 600), lead_session_id:)
    let assert [part] = parts(turn, "first", 1)
    let part = delegation.Part(..part, session_id:)
    let assert Ok(_) = delegation.add(database, new, [part])
    part
  }
  let circle = [lead(one, two), lead(two, one)]
  assert below(database, one) == links(circle)
  assert below(database, two) == links(circle)
}

fn blank(part: delegation.Part) -> delegation.Part {
  delegation.Part(..part, title: "", instructions: "")
}

pub fn a_conversation_knows_the_split_it_works_for_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let split = added(database, turn)
  let assert [_, second] = split.parts
  assert delegation.of_part(database, second.session_id) == Ok(Some(split))
  assert delegation.of_part(database, split.lead_session_id) == Ok(None)
}

pub fn a_closed_split_is_not_open_and_stays_as_it_was_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let split = added(database, turn)
  let is_open = fn() {
    let assert Ok(open) = delegation.open(database)
    list.any(open, fn(found) { found.lead_turn_id == turn })
  }
  assert is_open()
  assert delegation.open_deadline(database, turn) == Ok(Some(split.deadline))
  assert delegation.close(database, turn, "first") == Ok(Nil)
  assert delegation.close(database, turn, "first") == Ok(Nil)
  assert !is_open()
  assert delegation.open_deadline(database, turn) == Ok(None)
  let assert Ok(Some(closed)) = delegation.find(database, turn, "first")
  assert closed.closed
  // It was closed in time, so it never counts as expired.
  assert !closed.expired
}

pub fn the_clock_of_the_database_ends_a_split_test() -> Nil {
  use database <- with_db
  let turn = fresh("turn")
  let assert Ok(split) =
    delegation.add(database, new(turn, 1), parts(turn, "first", 2))
  assert !split.expired
  process.sleep(1100)
  let assert Ok(Some(late)) = delegation.find(database, turn, "first")
  assert late.expired
}
