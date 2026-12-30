import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import memory
import memory/database
import memory/database/sql
import memory/index_store/postgres as index_store
import memory/ports.{type Engine}
import memory/word_engine
import pog

const down = ports.EngineUnavailable("status 500")

fn found(
  conn: pog.Connection,
  engine: Engine,
  person: String,
) -> Result(List(String), memory.Refusal) {
  case
    memory.search(
      conn,
      engine,
      person:,
      where: memory.Everywhere,
      query: "text",
      limit: 5,
    )
  {
    Ok(records) -> Ok(list.map(records, fn(record) { record.record_id }))
    Error(refusal) -> Error(refusal)
  }
}

pub fn a_rebuild_takes_every_record_and_nothing_else_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let scope = "person/" <> ann
  let assert Ok(Nil) = engine.put([ports.Document("left-over", scope, "text")])
  let assert Ok(all) = sql.every_record(conn)
  assert memory.rebuild_index(conn, engine)
    == Ok(Some(memory.Rebuilt(records: all.count, refused: [])))
  assert word_engine.finds(engine, "text", [scope]) == [id]
  assert found(conn, engine, ann) == Ok([id])
}

/// The versions of the changes that wait for the index.
fn versions(conn: pog.Connection, ids: List(String)) -> List(Int) {
  let assert Ok(found) = sql.waiting_changes(conn, ids)
  list.map(found.rows, fn(row) { row.version })
}

/// Every record would be written anew every two seconds while the server is away.
pub fn a_build_that_cannot_begin_changes_no_record_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let engine = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, engine)
  let known = database.added(conn, ann, "text")
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  let id = database.added(conn, ann, "text")
  let before = versions(conn, [known, id])
  assert list.length(before) == 1

  let away = ports.Engine(..engine, clear: fn() { Error(down) })
  let why = memory.TryAgain("engine words: status 500")
  assert memory.rebuild_index(conn, away) == Error(why)
  assert memory.update_index(conn, away) == Error(why)
  assert memory.update_index(conn, away) == Error(why)
  assert versions(conn, [known, id]) == before
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)

  // It was not emptied, so the next pass begins with that.
  let scope = "person/" <> ann
  let assert Ok(Nil) = engine.put([ports.Document("left-over", scope, "text")])
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert list.length(word_engine.finds(engine, "text", [scope])) == 2
  let assert Ok([_, _]) = found(conn, engine, ann)
  Nil
}

pub fn a_build_that_broke_off_goes_on_with_the_rest_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let ids = list.repeat("text", 120) |> list.map(database.added(conn, ann, _))
  let engine = word_engine.start("words")
  let first = process.new_subject()
  let breaking =
    word_engine.telling(engine, first) |> word_engine.failing_after(1, down)
  assert memory.rebuild_index(conn, breaking)
    == Error(memory.TryAgain("engine words: status 500"))
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)

  let rest = process.new_subject()
  let going_on =
    ports.Engine(..word_engine.telling(engine, rest), clear: fn() {
      panic as "what is in the index was thrown away"
    })
  assert memory.update_index(conn, going_on) == Ok(memory.Updated([]))
  let #(first, rest) = #(all(first), all(rest))
  let assert Ok(every) = sql.every_record(conn)
  assert list.length(first) == 50
  assert list.length(rest) == every.count - 50
  assert !list.any(rest, list.contains(first, _))
  assert versions(conn, ids) == []
  let assert Ok([_, ..]) = found(conn, engine, ann)

  // The command begins anew, also when a build is half done.
  let assert Error(_) = memory.rebuild_index(conn, breaking)
  let assert Ok(Nil) =
    engine.put([ports.Document("left-over", "person/" <> ann, "unique")])
  let assert Ok(Some(_)) = memory.rebuild_index(conn, engine)
  assert word_engine.finds(engine, "unique", ["person/" <> ann]) == []
}

fn all(ids: Subject(String)) -> List(String) {
  case process.receive(ids, within: 0) {
    Ok(id) -> [id, ..all(ids)]
    Error(Nil) -> []
  }
}

/// The lease ran out during `clear`: only its new holder can start filling.
pub fn a_rebuild_cannot_fill_an_index_after_it_lost_the_lease_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let newer = ports.Engine(..engine, clear: fn() { Error(down) })
  let overtaken =
    ports.Engine(..engine, clear: fn() {
      let assert Ok(_) = sql.expire_lease(conn)
      assert memory.rebuild_index(conn, newer)
        == Error(memory.TryAgain("engine words: status 500"))
      engine.clear()
    })
  assert memory.rebuild_index(conn, overtaken) == Ok(None)
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  // The new holder failed to clear, so the next pass must clear before filling.
  assert memory.update_index(conn, newer)
    == Error(memory.TryAgain("engine words: status 500"))
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert found(conn, engine, ann) == Ok([id])
}

/// A newer build has begun filling under its own lease but is incomplete.
pub fn only_the_holder_of_the_lease_finishes_a_build_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let newer = word_engine.failing_after(engine, 0, down)
  let overtaken =
    word_engine.during_first_put(engine, fn() {
      let assert Ok(_) = sql.expire_lease(conn)
      assert memory.rebuild_index(conn, newer)
        == Error(memory.TryAgain("engine words: status 500"))
      Nil
    })
  assert memory.rebuild_index(conn, overtaken) == Ok(None)
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  let resuming =
    ports.Engine(..engine, clear: fn() {
      panic as "the newer build was discarded"
    })
  assert memory.update_index(conn, resuming) == Ok(memory.Updated([]))
  assert found(conn, engine, ann) == Ok([id])
}

/// Both writes require the holder, even when the old build used the same engine.
pub fn index_build_writes_reject_a_stale_holder_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let engine = word_engine.start("words")
  let assert Ok(Some(old)) = index_store.take(conn)
  let assert Ok(_) = sql.expire_lease(conn)
  let assert Ok(Some(current)) = index_store.take(conn)
  assert index_store.start(conn, current, engine.name) == Ok(ports.Held)
  assert index_store.fill(conn, old, engine.name) == Ok(ports.Lost)
  assert index_store.fill(conn, current, engine.name) == Ok(ports.Held)
  assert index_store.finish(conn, old, engine.name) == Ok(None)
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  assert index_store.release(conn, current) == Ok(Nil)
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
}

/// Search answers only when the last batch is in, and a change that comes in
/// between is part of the index.
pub fn an_index_is_ready_only_when_it_is_complete_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let first = database.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let watched =
    word_engine.during_first_put(engine, fn() {
      assert found(conn, engine, ann) == Error(memory.IndexNotReady)
      let _ = database.added(conn, ann, "text too")
      Nil
    })
  let assert Ok(Some(_)) = memory.rebuild_index(conn, watched)
  let assert Ok(ids) = found(conn, engine, ann)
  assert list.length(ids) == 2
  assert list.contains(ids, first)
}

/// `restored` forgets the index: a build that still runs must not call it ready.
pub fn an_index_forgotten_during_a_rebuild_is_not_ready_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let forgetting =
    word_engine.during_first_put(engine, fn() {
      let assert Ok(Nil) = memory.forget_index(conn)
      Nil
    })
  assert memory.rebuild_index(conn, forgetting) == Ok(None)
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  assert memory.update_index(conn, engine) == Ok(memory.Updated([]))
  assert found(conn, engine, ann) == Ok([id])
}
