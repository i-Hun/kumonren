import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import memory
import memory/database
import memory/database/sql
import memory/ports.{type Engine}
import memory/word_engine
import pog

const down = ports.EngineUnavailable("status 500")

/// An index with every record that there is now.
fn built(conn: pog.Connection) -> Engine {
  let engine = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, engine)
  engine
}

/// Which of these records have an entry that is out of date.
fn waiting(conn: pog.Connection, ids: List(String)) -> List(String) {
  let assert Ok(found) = sql.waiting_changes(conn, ids)
  list.map(found.rows, fn(row) { row.record_id })
}

fn refused(conn: pog.Connection, ids: List(String)) -> List(String) {
  let assert Ok(found) = sql.waiting_changes(conn, ids)
  list.filter(found.rows, fn(row) { row.refused })
  |> list.map(fn(row) { row.record_id })
}

pub fn every_change_of_a_record_waits_for_the_index_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let store = memory.postgres(conn)
  let caught_up = fn(id) {
    assert waiting(conn, [id]) == [id]
    assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
    assert waiting(conn, [id]) == []
  }
  let id = database.added(conn, ann, "one")
  caught_up(id)
  let assert Ok(memory.Repeated) =
    memory.add(store, person: ann, record_id: id, text: "one")
  let correct = fn(text) {
    memory.correct(store, ann, None, record_id: id, text:)
  }
  assert correct("one") == Ok(Nil)
  // Nothing changed, so there is nothing to do.
  assert waiting(conn, [id]) == []
  assert correct("two") == Ok(Nil)
  caught_up(id)
  let copy = database.shared(conn, ann, id, team)
  assert waiting(conn, [id]) == []
  caught_up(copy)
  assert word_engine.finds(engine, "two", ["team/" <> team.0]) == [copy]
  assert memory.delete(store, ann, None, record_id: id) == Ok(Nil)
  caught_up(id)
  assert word_engine.finds(engine, "two", ["person/" <> ann]) == []
}

pub fn an_engine_that_fails_halfway_loses_no_change_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  // More than one batch, so the first one gets through.
  let ids = list.repeat("late", 60) |> list.map(database.added(conn, ann, _))
  let failing = word_engine.failing_after(engine, 1, down)
  assert memory.update_index(conn, failing)
    == Error(memory.TryAgain("engine words: status 500"))
  assert list.length(waiting(conn, ids)) == 10
  let defect = word_engine.failing_after(engine, 0, ports.EngineDefect("bad"))
  assert memory.update_index(conn, defect)
    == Error(memory.Failed("engine words: bad"))
  assert list.length(waiting(conn, ids)) == 10
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert waiting(conn, ids) == []
  assert list.length(word_engine.finds(engine, "late", ["person/" <> ann]))
    == 50
}

pub fn a_deleted_record_waits_until_the_engine_removed_it_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "gone")
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  let assert Ok(Nil) =
    memory.delete(memory.postgres(conn), ann, None, record_id: id)
  let failing = ports.Engine(..engine, remove: fn(_) { Error(down) })
  assert memory.update_index(conn, failing)
    == Error(memory.TryAgain("engine words: status 500"))
  assert waiting(conn, [id]) == [id]
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert waiting(conn, [id]) == []
  assert word_engine.finds(engine, "gone", ["person/" <> ann]) == []
}

pub fn a_change_while_the_engine_works_is_not_lost_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "before")
  let engine =
    word_engine.during_first_put(engine, fn() {
      let assert Ok(Nil) =
        memory.correct(store, ann, None, record_id: id, text: "after")
      Nil
    })
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert waiting(conn, [id]) == []
  assert word_engine.finds(engine, "before", ["person/" <> ann]) == []
  assert word_engine.finds(engine, "after", ["person/" <> ann]) == [id]
}

pub fn of_two_passes_at_once_one_is_busy_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let _ = database.added(conn, database.someone(conn), "text")
  let answers = process.new_subject()
  let outer =
    word_engine.during_first_put(engine, fn() {
      process.send(answers, memory.update_index(conn, engine))
      // Nor does a rebuild start under a pass that works.
      let assert Ok(None) = memory.rebuild_index(conn, engine)
      Nil
    })
  assert memory.update_index(conn, outer) == Ok(memory.Updated([]))
  assert process.receive(answers, within: 0) == Ok(Ok(memory.Busy))
  // The lease was given back.
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

/// A deletion does not wait for a document that the engine cannot take now.
pub fn deleted_records_leave_before_new_ones_come_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let gone = database.added(conn, ann, "gone")
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  let new = [
    database.added(conn, ann, "new"),
    database.added(conn, ann, "newer"),
  ]
  let assert Ok(Nil) =
    memory.delete(memory.postgres(conn), ann, None, record_id: gone)
  let failing = word_engine.failing_after(engine, 0, down)
  let assert Error(memory.TryAgain(_)) = memory.update_index(conn, failing)
  assert word_engine.finds(engine, "gone", ["person/" <> ann]) == []
  assert waiting(conn, [gone, ..new]) == new
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

/// Nor for the many that have waited longer than the deletion.
pub fn a_deletion_passes_more_than_a_batch_of_new_records_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let gone = database.added(conn, ann, "gone")
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  let new = list.repeat("new", 60) |> list.map(database.added(conn, ann, _))
  let assert Ok(Nil) =
    memory.delete(memory.postgres(conn), ann, None, record_id: gone)
  let failing = word_engine.failing_after(engine, 0, down)
  let assert Error(memory.TryAgain(_)) = memory.update_index(conn, failing)
  assert word_engine.finds(engine, "gone", ["person/" <> ann]) == []
  assert waiting(conn, [gone, ..new]) == new
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

/// A wrong key is no fault of a record.
pub fn a_defect_of_the_setup_marks_no_record_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let ids = [database.added(conn, ann, "one"), database.added(conn, ann, "two")]
  let locked =
    word_engine.failing_after(engine, 0, ports.EngineDefect("status 401"))
  assert memory.update_index(conn, locked)
    == Error(memory.Failed("engine words: status 401"))
  assert refused(conn, ids) == []
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert waiting(conn, ids) == []
}

/// The refusal is told once, so a later error must not swallow it.
pub fn a_refusal_before_an_error_is_told_with_it_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let bad = database.added(conn, ann, "bad")
  let picky = word_engine.refusing(engine, "bad")
  // The batch, the bad record by itself, and then the server is away.
  let failing = word_engine.failing_after(picky, 2, down)
  let next = database.added(conn, ann, "next")
  assert memory.update_index(conn, failing)
    == Error(memory.TryAgain(
      "engine words: status 500; before that the engine refused these records: "
      <> bad,
    ))
  assert refused(conn, [bad, next]) == [bad]
  assert memory.update_index(conn, picky) == Ok(memory.Updated([]))
  assert waiting(conn, [bad, next]) == [bad]
}

pub fn several_refusals_before_an_error_are_told_in_one_list_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let first = database.added(conn, ann, "bad one")
  let second = database.added(conn, ann, "bad two")
  let _ = database.added(conn, ann, "next")
  // The batch, each bad record by itself, and then the server is away.
  let failing =
    word_engine.refusing(engine, "bad") |> word_engine.failing_after(3, down)
  assert memory.update_index(conn, failing)
    == Error(memory.TryAgain(
      "engine words: status 500; before that the engine refused these records: "
      <> first
      <> ", "
      <> second,
    ))
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

/// The refused text is not the one that the record has by then.
pub fn a_change_during_a_refusal_is_not_refused_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "bad")
  let picky =
    word_engine.refusing(engine, "bad")
    |> word_engine.during_first_put(fn() {
      let assert Ok(Nil) =
        memory.correct(
          memory.postgres(conn),
          ann,
          None,
          record_id: id,
          text: "good",
        )
      Nil
    })
  let assert Ok(memory.Updated(_)) = memory.update_index(conn, picky)
  assert waiting(conn, [id]) == []
  assert word_engine.finds(engine, "good", ["person/" <> ann]) == [id]
}

/// A hub that was killed holds the index until its lease ends, and one that
/// lost the lease stops.
pub fn a_lease_that_ran_out_is_taken_over_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let ann = database.someone(conn)
  let ids = list.repeat("text", 60) |> list.map(database.added(conn, ann, _))
  let slow =
    word_engine.during_first_put(engine, fn() {
      let assert Ok(_) = sql.expire_lease(conn)
      assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
      let _ = database.added(conn, ann, "for the next pass")
      Nil
    })
  assert memory.update_index(conn, slow) == Ok(memory.Busy)
  assert waiting(conn, ids) == []

  let started = process.new_subject()
  let dead =
    process.spawn_unlinked(fn() {
      word_engine.during_first_put(engine, fn() {
        process.send(started, Nil)
        process.sleep_forever()
      })
      |> memory.update_index(conn, _)
    })
  let assert Ok(Nil) = process.receive(started, within: 5000)
  process.kill(dead)
  assert memory.update_index(conn, engine) == Ok(memory.Busy)
  let assert Ok(_) = sql.expire_lease(conn)
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

pub fn a_pass_builds_an_index_that_nobody_has_test() -> Nil {
  use conn <- database.with_db
  let _ = built(conn)
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "old text")
  assert memory.forget_index(conn) == Ok(Nil)
  let engine = word_engine.start("words")
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert word_engine.finds(engine, "old", ["person/" <> ann]) == [id]
}

pub fn the_index_of_another_engine_is_left_alone_test() -> Nil {
  use conn <- database.with_db
  let engine = built(conn)
  let id = database.added(conn, database.someone(conn), "text")
  let other = word_engine.broken("other", ports.EngineDefect("was called"))
  assert memory.update_index(conn, other) == Ok(memory.NeedsRebuild)
  assert waiting(conn, [id]) == [id]
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

pub fn a_pass_without_a_database_is_a_refusal_test() -> Nil {
  use conn <- database.away
  assert memory.update_index(conn, word_engine.start("words"))
    == Error(memory.TryAgain("no answer from the database"))
}
