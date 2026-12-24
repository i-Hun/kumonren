//// Runs the contract of a search engine against a real one. By hand, because it
//// needs that server: `gleam run -m engine_check`. It empties the index of the
//// engine and leaves it empty, and it writes people and records into the
//// database, so give it a server and a database of its own.
////
//// KUMOREN_TEST_ENGINE=hindsight, KUMOREN_TEST_HINDSIGHT_URL,
//// KUMOREN_TEST_HINDSIGHT_KEY and DATABASE_URL.

import envoy
import ffi
import gleam/io
import gleam/result
import memory
import memory/db
import memory/engine_contract
import memory/ports.{type Engine}

/// A reranker without a GPU is slow, and this check is not about speed.
const timeout_ms = 120_000

pub fn main() -> Nil {
  let checked = {
    use _ <- result.try(setting("DATABASE_URL"))
    use engine <- result.map(chosen())
    // What we call blank is what the engine refuses.
    let assert Error(ports.DocumentRefused(_)) =
      engine.put([ports.Document("blank", "person/nobody", "\u{00A0}")])
    db.with_db(engine_contract.check(_, engine))
    engine.name
  }
  case checked {
    Ok(name) -> io.println("engine contract: ok, " <> name)
    Error(reason) -> {
      io.println_error("engine contract: not run, " <> reason)
      ffi.halt(1)
    }
  }
}

fn chosen() -> Result(Engine, String) {
  use name <- result.try(setting("KUMOREN_TEST_ENGINE"))
  case name {
    "hindsight" -> {
      use url <- result.try(setting("KUMOREN_TEST_HINDSIGHT_URL"))
      use key <- result.map(setting("KUMOREN_TEST_HINDSIGHT_KEY"))
      memory.hindsight(url:, key:, timeout_ms:)
    }
    _ -> Error("no engine is called " <> name)
  }
}

fn setting(name: String) -> Result(String, String) {
  envoy.get(name) |> result.replace_error(name <> " is not set")
}
