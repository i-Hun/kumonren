//// Runs the contract of a search engine against a real one. By hand, because it
//// needs that server: `gleam run -m engine_check`. It empties the index of the
//// engine and leaves it empty, and it writes people and records into the
//// database, so give it a server and a database of its own.
////
//// DATABASE_URL and KUMONREN_TEST_ENGINE:
//// - `hindsight`, with KUMONREN_TEST_HINDSIGHT_URL and
////   KUMONREN_TEST_HINDSIGHT_KEY;
//// - `postgres`, with KUMONREN_TEST_EMBEDDINGS_URL and
////   KUMONREN_TEST_RERANKER_URL;
//// - `switch`, with all four: from each of the two engines to the other.

import envoy
import ffi
import gleam/io
import gleam/result
import memory
import memory/database
import memory/engine_contract
import memory/ports.{type Engine}
import pog

/// A reranker without a GPU is slow, and this check is not about speed.
const timeout_ms = 120_000

type NotRun {
  NotSet(name: String)
  UnknownEngine(name: String)
}

fn to_string(reason: NotRun) -> String {
  case reason {
    NotSet(name:) -> name <> " is not set"
    UnknownEngine(name:) -> "no engine is called " <> name
  }
}

pub fn main() -> Nil {
  let checked = {
    use _ <- result.try(setting("DATABASE_URL"))
    use name <- result.try(setting("KUMONREN_TEST_ENGINE"))
    use check <- result.map(chosen(name))
    database.with_db(check)
    name
  }
  case checked {
    Ok(name) -> io.println("engine contract: ok, " <> name)
    Error(reason) -> {
      io.println_error("engine contract: not run, " <> to_string(reason))
      ffi.halt(1)
    }
  }
}

fn chosen(name: String) -> Result(fn(pog.Connection) -> Nil, NotRun) {
  case name {
    "hindsight" -> {
      use engine <- result.map(hindsight())
      fn(database) {
        // What we call blank is what Hindsight refuses.
        let assert Error(ports.DocumentRefused(_)) =
          engine.put([
            ports.Document("blank", "person/nobody", "\u{00A0}"),
          ])
        engine_contract.check(database, engine)
      }
    }
    "postgres" -> {
      use postgres <- result.map(postgres())
      fn(database) { engine_contract.check(database, postgres(database)) }
    }
    "switch" -> {
      use first <- result.try(hindsight())
      use postgres <- result.map(postgres())
      fn(database) {
        let second = postgres(database)
        engine_contract.check_switch(database, first, second)
        engine_contract.check_switch(database, second, first)
        let assert Ok(Nil) = first.clear()
        let assert Ok(Nil) = second.clear()
        Nil
      }
    }
    _ -> Error(UnknownEngine(name))
  }
}

fn hindsight() -> Result(Engine, NotRun) {
  use url <- result.try(setting("KUMONREN_TEST_HINDSIGHT_URL"))
  use key <- result.map(setting("KUMONREN_TEST_HINDSIGHT_KEY"))
  memory.hindsight(url:, key:, timeout_ms:)
}

fn postgres() -> Result(fn(pog.Connection) -> Engine, NotRun) {
  use embeddings_url <- result.try(setting("KUMONREN_TEST_EMBEDDINGS_URL"))
  use reranker_url <- result.map(setting("KUMONREN_TEST_RERANKER_URL"))
  fn(database) {
    memory.postgres_engine(
      database,
      embeddings_url:,
      reranker_url:,
      timeout_ms:,
    )
  }
}

fn setting(name: String) -> Result(String, NotRun) {
  envoy.get(name) |> result.replace_error(NotSet(name))
}
