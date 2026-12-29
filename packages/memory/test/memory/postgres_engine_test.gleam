//// The engine in the PostgreSQL of the hub, with models that need no server.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{Some}
import memory
import memory/database
import memory/database/sql
import memory/engine_contract
import memory/fake_models
import memory/ports.{
  Document, DocumentRefused, EngineDefect, EngineUnavailable, Query,
}
import memory/postgres_engine
import memory/text_models.{type Models, Models, NoAnswer, Score, Status}
import memory/word_engine
import pog

fn engine(database: pog.Connection, models: Models) -> ports.Engine {
  postgres_engine.engine(database, models, timeout_ms: 10_000)
}

fn vectors(database: pog.Connection) -> Int {
  let assert Ok(found) = sql.count_vectors(database)
  let assert [row] = found.rows
  row.vectors
}

pub fn the_postgres_engine_keeps_the_contract_test() -> Nil {
  use conn <- database.with_db
  let engine = engine(conn, fake_models.models())
  assert engine.name == "postgres"
  engine_contract.check(conn, engine)
}

pub fn a_switch_between_engines_keeps_records_and_rights_test() -> Nil {
  use conn <- database.with_db
  let words = word_engine.start("words")
  let postgres = engine(conn, fake_models.models())
  engine_contract.check_switch(conn, words, postgres)
  engine_contract.check_switch(conn, postgres, words)
}

/// There is never a second index.
pub fn a_build_of_another_engine_empties_the_vectors_test() -> Nil {
  use conn <- database.with_db
  let _ = database.added(conn, database.someone(conn), "a record to index")
  let assert Ok(Some(_)) =
    memory.rebuild_index(conn, engine(conn, fake_models.models()))
  assert vectors(conn) > 0
  // Also when the other engine then fails.
  let broken = word_engine.broken("broken", EngineUnavailable("away"))
  let assert Error(memory.TryAgain(_)) = memory.rebuild_index(conn, broken)
  assert vectors(conn) == 0
}

fn documents(count: Int) -> List(ports.Document) {
  list.repeat(Nil, count)
  |> list.map(fn(_) { Document(database.fresh("m"), "person/ann", "green tea") })
}

/// Tells of every call of the models.
fn telling(models: Models, calls: Subject(List(String))) -> Models {
  Models(
    embed: fn(texts, timeout_ms) {
      process.send(calls, texts)
      models.embed(texts, timeout_ms)
    },
    rerank: fn(query, texts, timeout_ms) {
      process.send(calls, [query, ..texts])
      models.rerank(query, texts, timeout_ms)
    },
  )
}

fn made(calls: Subject(List(String))) -> List(List(String)) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..made(calls)]
    Error(Nil) -> []
  }
}

pub fn passages_are_embedded_in_chunks_of_32_test() -> Nil {
  use conn <- database.with_db
  let calls = process.new_subject()
  let engine = engine(conn, telling(fake_models.models(), calls))
  assert engine.clear() == Ok(Nil)
  assert engine.put(documents(70)) == Ok(Nil)
  let chunks = made(calls)
  assert list.map(chunks, list.length) == [32, 32, 6]
  let assert [[first, ..], ..] = chunks
  assert first == "passage: green tea"
  assert vectors(conn) == 70
  assert engine.put([]) == Ok(Nil)
  assert made(calls) == []
  assert engine.clear() == Ok(Nil)
  assert vectors(conn) == 0
}

fn embedding(embed: fn(List(String)) -> List(List(Float))) -> Models {
  Models(..fake_models.models(), embed: fn(texts, _) { Ok(embed(texts)) })
}

fn failing(failure: text_models.Failure) -> Models {
  Models(embed: fn(_, _) { Error(failure) }, rerank: fn(_, _, _) {
    Error(failure)
  })
}

pub fn a_broken_answer_of_the_embeddings_writes_nothing_test() -> Nil {
  use conn <- database.with_db
  let good = fake_models.embedding
  assert engine(conn, fake_models.models()).clear() == Ok(Nil)
  let put = fn(models, count) { engine(conn, models).put(documents(count)) }
  list.each(
    [
      // Too few and too many vectors.
      fn(texts) { list.map(texts, good) |> list.drop(1) },
      fn(texts) { [good("more"), ..list.map(texts, good)] },
      // Too short, too long and no unit vector.
      fn(texts) { list.map(texts, fn(_) { list.repeat(0.0, 383) }) },
      fn(texts) { list.map(texts, fn(_) { list.repeat(0.0, 385) }) },
      fn(texts) { list.map(texts, fn(_) { list.repeat(1.0e39, 384) }) },
    ],
    fn(embed) {
      let assert Error(EngineDefect(_)) = put(embedding(embed), 3)
    },
  )
  // The second chunk is wrong, and the first one is not written either.
  let second = fn(texts) {
    case list.length(texts) {
      32 -> list.map(texts, good)
      _ -> []
    }
  }
  let assert Error(EngineDefect(_)) = put(embedding(second), 40)

  assert put(failing(NoAnswer("timeout")), 1)
    == Error(EngineUnavailable("put: timeout"))
  assert put(failing(Status(429)), 1)
    == Error(EngineUnavailable("put: status 429"))
  assert put(failing(Status(503)), 1)
    == Error(EngineUnavailable("put: status 503"))
  assert put(failing(Status(400)), 1) == Error(EngineDefect("put: status 400"))
  assert put(failing(Status(413)), 1)
    == Error(DocumentRefused("put: status 413"))
  assert put(failing(Status(422)), 1)
    == Error(DocumentRefused("put: status 422"))
  let assert Error(EngineDefect(_)) = put(failing(text_models.Unreadable), 1)
  assert vectors(conn) == 0
}

pub fn a_broken_answer_of_a_model_fails_the_search_test() -> Nil {
  use conn <- database.with_db
  let person = database.someone(conn)
  let scope = "person/" <> person
  let one = database.added(conn, person, "green tea")
  let two = database.added(conn, person, "black coffee")
  assert engine(conn, fake_models.models()).put([
      Document(one, scope, "green tea"),
      Document(two, scope, "black coffee"),
    ])
    == Ok(Nil)
  let search = fn(models) {
    engine(conn, models).search(Query("green tea", [scope], 50))
  }
  let reranking = fn(scores) {
    Models(..fake_models.models(), rerank: fn(_, _, _) {
      Ok(list.map(scores, fn(index) { Score(index:, score: 1.0) }))
    })
  }
  list.each([[0], [0, 0], [0, 2], [0, 1, 1], [-1, 0]], fn(indexes) {
    let assert Error(EngineDefect(_)) = search(reranking(indexes))
  })
  let assert Error(EngineDefect(_)) = search(embedding(fn(_) { [] }))
  let assert Error(EngineDefect(_)) =
    search(embedding(fn(_) { [list.repeat(0.0, 12)] }))
  assert search(failing(NoAnswer("no connection")))
    == Error(EngineUnavailable("search: no connection"))
  assert search(failing(Status(503)))
    == Error(EngineUnavailable("search: status 503"))
  // A question is no document.
  assert search(failing(Status(422)))
    == Error(EngineDefect("search: status 422"))
  let no_reranker =
    Models(..fake_models.models(), rerank: fn(_, _, _) { Error(Status(413)) })
  assert search(no_reranker) == Error(EngineDefect("search: status 413"))
}

pub fn the_reranker_orders_and_ties_keep_the_vector_order_test() -> Nil {
  use conn <- database.with_db
  let person = database.someone(conn)
  let scope = "person/" <> person
  let texts = ["green tea", "green tea with milk", "a parrot", "gone soon"]
  let ids = list.map(texts, database.added(conn, person, _))
  let assert [near, middle, far, gone] = ids
  let calls = process.new_subject()
  let scored = fn(score: fn(String) -> Float) {
    let models =
      Models(..fake_models.models(), rerank: fn(_, texts, _) {
        Ok(
          list.index_map(texts, fn(text, index) {
            Score(index:, score: score(text))
          })
          |> list.reverse,
        )
      })
    engine(conn, telling(models, calls))
  }
  let documents =
    list.map2(ids, texts, fn(id, text) { Document(id, scope, text) })
  assert scored(fn(_) { 0.0 }).put(documents) == Ok(Nil)
  let assert Ok(Nil) =
    memory.delete(memory.postgres(conn), person, option.None, record_id: gone)
  let _ = made(calls)
  let search = fn(engine: ports.Engine, limit) {
    engine.search(Query("green tea", [scope], limit))
  }
  assert search(scored(fn(_) { 1.0 }), 50) == Ok([near, middle, far])
  // The deleted record was not sent to the reranker.
  assert made(calls)
    == [
      ["query: green tea"],
      ["green tea", "green tea", "green tea with milk", "a parrot"],
    ]
  let parrots_first = fn(text) {
    case text {
      "a parrot" -> 2.0
      _ -> -1.5
    }
  }
  assert search(scored(parrots_first), 50) == Ok([far, near, middle])
  assert search(scored(parrots_first), 1) == Ok([far])
  let _ = made(calls)

  // Nothing to rank: the reranker is not asked, and without a scope no model.
  let nobody = Query("green tea", ["person/" <> database.fresh("p")], 5)
  assert scored(fn(_) { 1.0 }).search(nobody) == Ok([])
  assert made(calls) == [["query: green tea"]]
  assert scored(fn(_) { 1.0 }).search(Query("green tea", [], 5)) == Ok([])
  assert made(calls) == []

  // A vector with another scope than its record finds nothing.
  let other = "person/" <> database.someone(conn)
  let engine = scored(fn(_) { 1.0 })
  assert engine.put([Document(near, other, "green tea")]) == Ok(Nil)
  assert engine.search(Query("green tea", [other], 5)) == Ok([])
}

pub fn only_the_best_300_vectors_are_reranked_test() -> Nil {
  use conn <- database.with_db
  let person = database.someone(conn)
  let scope = "person/" <> person
  let calls = process.new_subject()
  let engine = engine(conn, telling(fake_models.models(), calls))
  let documents =
    list.repeat(Nil, 302)
    |> list.map(fn(_) {
      Document(database.added(conn, person, "green tea"), scope, "green tea")
    })
  assert engine.put(documents) == Ok(Nil)
  let _ = made(calls)
  let assert Ok(found) = engine.search(Query("green tea", [scope], 400))
  assert list.length(found) == 300
  let assert [_, [_, ..texts]] = made(calls)
  assert list.length(texts) == 300
  assert engine.clear() == Ok(Nil)
}
