import gleam/list
import gleam/option.{None, Some}
import memory
import memory/db
import memory/db/sql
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
  use conn <- db.with_db
  let ann = db.someone(conn)
  let id = db.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let scope = "person/" <> ann
  let assert Ok(Nil) = engine.put([ports.Document("left-over", scope, "text")])
  let assert Ok(all) = sql.every_record(conn)
  assert memory.rebuild_index(conn, engine) == Ok(Some(all.count))
  assert word_engine.finds(engine, "text", [scope]) == [id]
  assert found(conn, engine, ann) == Ok([id])
}

pub fn an_interrupted_rebuild_is_completed_by_the_next_pass_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let id = db.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, engine)
  assert found(conn, engine, ann) == Ok([id])

  // It cannot be emptied, or takes no document.
  let locked = ports.Engine(..engine, clear: fn() { Error(down) })
  let full = word_engine.failing_after(engine, 0, down)
  list.each([locked, full], fn(failing) {
    assert memory.rebuild_index(conn, failing) == Error(memory.TryAgain)
    assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  })
  // Entries that got in before it broke off do not survive either.
  let scope = "person/" <> ann
  let assert Ok(Nil) = engine.put([ports.Document("left-over", scope, "text")])
  assert memory.update_index(conn, engine) == Ok(memory.Updated)
  assert found(conn, engine, ann) == Ok([id])
  assert word_engine.finds(engine, "text", [scope]) == [id]
}

/// Search answers only when the last batch is in, and a change that comes in
/// between is part of the index.
pub fn an_index_is_ready_only_when_it_is_complete_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let first = db.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let watched =
    word_engine.during_first_put(engine, fn() {
      assert found(conn, engine, ann) == Error(memory.IndexNotReady)
      let _ = db.added(conn, ann, "text too")
      Nil
    })
  let assert Ok(Some(_)) = memory.rebuild_index(conn, watched)
  let assert Ok(ids) = found(conn, engine, ann)
  assert list.length(ids) == 2
  assert list.contains(ids, first)
}

/// `restored` forgets the index: a build that still runs must not call it ready.
pub fn an_index_forgotten_during_a_rebuild_is_not_ready_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let id = db.added(conn, ann, "text")
  let engine = word_engine.start("words")
  let forgetting =
    word_engine.during_first_put(engine, fn() {
      let assert Ok(Nil) = memory.forget_index(conn)
      Nil
    })
  assert memory.rebuild_index(conn, forgetting) == Ok(None)
  assert found(conn, engine, ann) == Error(memory.IndexNotReady)
  assert memory.update_index(conn, engine) == Ok(memory.Updated)
  assert found(conn, engine, ann) == Ok([id])
}
