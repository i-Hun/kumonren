import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import memory
import memory/db
import memory/db/sql
import memory/domain
import memory/engine_contract
import memory/ports
import memory/search_records/handler
import memory/word_engine
import rights

pub fn a_word_engine_keeps_the_contract_test() -> Nil {
  use conn <- db.with_db
  engine_contract.check(conn, word_engine.start("words"))
}

/// An engine that answers every question with every record there is, first
/// those that somebody has no right to see.
pub fn an_engine_cannot_give_a_right_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let #(ann, ben) = #(db.member(conn, team), db.member(conn, team))
  let secret = db.added(conn, ben, "a secret of ben")
  let copy =
    db.shared(conn, ben, db.added(conn, ben, "for the whole team"), team)
  let own = db.added(conn, ann, "of ann")
  let liar =
    ports.Engine(..word_engine.start("liar"), search: fn(_) {
      let assert Ok(all) = sql.every_record(conn)
      let ids = list.map(all.rows, fn(row) { row.record_id })
      Ok([secret, "no-such-record", copy, ..ids])
    })
  let assert Ok(Some(_)) = memory.rebuild_index(conn, liar)
  let search = fn(person, where) {
    memory.search(conn, liar, person:, where:, query: "secret", limit: 20)
    |> result.map(list.map(_, fn(record) { record.record_id }))
  }
  assert search(ann, memory.Everywhere) == Ok([copy, own])
  assert search(ann, memory.InTeam(team.0)) == Ok([copy])
  assert search(db.someone(conn), memory.Everywhere) == Ok([])
}

/// The right is lost while the engine thinks.
pub fn a_right_is_asked_for_after_the_engine_answered_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let #(ann, ben) = #(db.member(conn, team), db.member(conn, team))
  let copy = db.shared(conn, ann, db.added(conn, ann, "for the team"), team)
  let words = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, words)
  let search = fn(engine, person, where) {
    memory.search(conn, engine, person:, where:, query: "team", limit: 5)
    |> result.map(list.map(_, fn(record) { record.record_id }))
  }
  assert search(words, ben, memory.Everywhere) == Ok([copy])
  let slow = fn(work: fn() -> Nil) {
    ports.Engine(..words, search: fn(query) {
      work()
      words.search(query)
    })
  }
  let leave = fn(seen) { fn() { db.role(conn, team, ben, None, seen) } }
  assert search(slow(leave(1)), ben, memory.Everywhere) == Ok([])
  db.role(conn, team, ben, Some(rights.Member), 2)
  assert search(slow(leave(3)), ben, memory.InTeam(team.0))
    == Error(memory.NotFound)
  let shut_out = fn() {
    let assert Ok(Nil) = db.shut_out(conn, ben)
    Nil
  }
  assert search(slow(shut_out), ben, memory.Everywhere)
    == Error(memory.NotFound)
}

pub fn an_index_that_is_not_ready_is_not_asked_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let search = fn(engine) {
    memory.search(
      conn,
      engine,
      person: ann,
      where: memory.Everywhere,
      query: "tea",
      limit: 5,
    )
  }
  let words = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, words)
  assert search(words) == Ok([])
  assert memory.forget_index(conn) == Ok(Nil)
  let asked =
    ports.Engine(..words, search: fn(_) { panic as "the engine was asked" })
  assert search(asked) == Error(memory.IndexNotReady)
}

/// What the engine then answered may be empty or half of it.
pub fn a_rebuild_that_starts_during_a_search_is_not_ready_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let _ = db.added(conn, ann, "tea")
  let words = word_engine.start("words")
  let assert Ok(Some(_)) = memory.rebuild_index(conn, words)
  let overtaken =
    ports.Engine(..words, search: fn(query) {
      assert memory.forget_index(conn) == Ok(Nil)
      words.search(query)
    })
  assert memory.search(
      conn,
      overtaken,
      person: ann,
      where: memory.Everywhere,
      query: "tea",
      limit: 5,
    )
    == Error(memory.IndexNotReady)
}

/// What the slice asks for, and the answers it gets.
fn store(state: ports.IndexState) -> ports.SearchStore {
  ports.SearchStore(
    scopes: fn(_, _) { Ok(["person/ann"]) },
    state: fn() { Ok(state) },
    read: fn(_, _, _) { Ok([]) },
  )
}

fn ask(
  engine: ports.Engine,
  text: String,
  limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  let state = ports.IndexState(engine: Some("words"), stage: domain.Ready)
  handler.handle(
    store(state),
    engine,
    person: "ann",
    where: domain.Everywhere,
    text:,
    limit:,
  )
}

pub fn a_question_is_text_of_a_limited_length_test() -> Nil {
  let words = word_engine.start("words")
  let invalid = fn(field) { Error(ports.Refused(domain.Invalid(field))) }
  assert ask(words, string.repeat("ё", 1000), 1) == Ok([])
  assert ask(words, "tea", 20) == Ok([])
  list.each(
    ["", " \n", "\u{00A0}", "a\u{0000}b", string.repeat("a", 1001)],
    fn(text) {
      assert ask(words, text, 5) == invalid("query")
    },
  )
  list.each([0, -1, 21], fn(limit) {
    assert ask(words, "tea", limit) == invalid("limit")
  })
}

pub fn a_failure_of_the_engine_is_a_refusal_test() -> Nil {
  assert ask(
      word_engine.broken("words", ports.EngineUnavailable("status 500")),
      "tea",
      5,
    )
    == Error(ports.StoreUnavailable("engine words: status 500"))
  assert ask(
      word_engine.broken("words", ports.EngineDefect("status 401")),
      "tea",
      5,
    )
    == Error(ports.StoreDefect(detail: "engine words: status 401"))
}

pub fn a_database_that_is_away_is_a_refusal_test() -> Nil {
  use conn <- db.away
  assert memory.search(
      conn,
      word_engine.start("words"),
      person: "local",
      where: memory.Everywhere,
      query: "tea",
      limit: 5,
    )
    == Error(memory.TryAgain("no answer from the database"))
}
