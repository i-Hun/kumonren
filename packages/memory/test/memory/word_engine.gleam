//// An engine in memory that ranks documents by the words they share with the
//// question, and engines that fail on purpose.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/otp/actor
import gleam/result
import gleam/set.{type Set}
import gleam/string
import memory/ports.{type Document, type Engine, type Query, Engine}

type Message {
  Put(documents: List(Document), done: Subject(Nil))
  Remove(record_ids: List(String), done: Subject(Nil))
  Search(query: Query, found: Subject(List(String)))
  Clear(done: Subject(Nil))
}

pub fn start(name: String) -> Engine {
  let assert Ok(started) =
    actor.new(dict.new()) |> actor.on_message(handle) |> actor.start
  let index = started.data
  Engine(
    name:,
    audience: ports.AllRecords,
    put: fn(documents) { Ok(process.call(index, 5000, Put(documents, _))) },
    remove: fn(ids) { Ok(process.call(index, 5000, Remove(ids, _))) },
    search: fn(query) { Ok(process.call(index, 5000, Search(query, _))) },
    clear: fn() { Ok(process.call(index, 5000, Clear)) },
  )
}

fn handle(
  index: Dict(String, Document),
  message: Message,
) -> actor.Next(Dict(String, Document), Message) {
  case message {
    Put(documents:, done:) -> {
      process.send(done, Nil)
      list.fold(documents, index, fn(index, document) {
        dict.insert(index, document.record_id, document)
      })
      |> actor.continue
    }
    Remove(record_ids:, done:) -> {
      process.send(done, Nil)
      actor.continue(dict.drop(index, record_ids))
    }
    Search(query:, found:) -> {
      process.send(found, best(index, query))
      actor.continue(index)
    }
    Clear(done:) -> {
      process.send(done, Nil)
      actor.continue(dict.new())
    }
  }
}

fn best(index: Dict(String, Document), query: Query) -> List(String) {
  let wanted = words(query.text)
  dict.values(index)
  |> list.filter(fn(document) { list.contains(query.scopes, document.scope) })
  |> list.map(fn(document) {
    let common = set.intersection(wanted, words(document.text))
    #(set.size(common), document.record_id)
  })
  |> list.filter(fn(scored) { scored.0 > 0 })
  |> list.sort(fn(one, other) { int.compare(other.0, one.0) })
  |> list.take(query.limit)
  |> list.map(fn(scored) { scored.1 })
}

fn words(text: String) -> Set(String) {
  string.lowercase(text) |> string.split(" ") |> set.from_list
}

/// Refuses every document from the `after`-th call of `put` on.
pub fn failing_after(
  engine: Engine,
  after: Int,
  error: ports.EngineError,
) -> Engine {
  let calls = counter()
  Engine(..engine, put: fn(documents) {
    case next(calls) > after {
      True -> Error(error)
      False -> engine.put(documents)
    }
  })
}

/// Refuses a batch with a document that holds this word, as Hindsight does, and
/// takes nothing of it.
pub fn refusing(engine: Engine, word: String) -> Engine {
  Engine(..engine, put: fn(documents) {
    case
      list.any(documents, fn(one: Document) {
        set.contains(words(one.text), word)
      })
    {
      True -> Error(ports.DocumentRefused("status 422"))
      False -> engine.put(documents)
    }
  })
}

/// Tells of every id that it is given.
pub fn telling(engine: Engine, ids: Subject(String)) -> Engine {
  Engine(..engine, put: fn(documents) {
    list.each(documents, fn(one: Document) { process.send(ids, one.record_id) })
    engine.put(documents)
  })
}

/// Does something once, in the middle of its first `put`: the documents have
/// been read and are not in the index yet.
pub fn during_first_put(engine: Engine, work: fn() -> Nil) -> Engine {
  let calls = counter()
  Engine(..engine, put: fn(documents) {
    case next(calls) {
      1 -> work()
      _ -> Nil
    }
    engine.put(documents)
  })
}

/// Fails in every call.
pub fn broken(name: String, error: ports.EngineError) -> Engine {
  Engine(
    name:,
    audience: ports.AllRecords,
    put: fn(_) { Error(error) },
    remove: fn(_) { Error(error) },
    search: fn(_) { Error(error) },
    clear: fn() { Error(error) },
  )
}

fn counter() -> Subject(Subject(Int)) {
  let assert Ok(started) =
    actor.new(1)
    |> actor.on_message(fn(count, answer: Subject(Int)) {
      process.send(answer, count)
      actor.continue(count + 1)
    })
    |> actor.start
  started.data
}

fn next(calls: Subject(Subject(Int))) -> Int {
  process.call(calls, 5000, fn(answer) { answer })
}

/// What the engine itself knows, without any right.
pub fn finds(
  engine: Engine,
  text: String,
  scopes: List(String),
) -> List(String) {
  engine.search(ports.Query(text:, scopes:, limit: 50)) |> result.unwrap([])
}
