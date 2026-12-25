//// Which engine searches the memory records. `hub/config` reads the environment
//// and calls this with its reader.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/base_url
import hub/company.{type Problem, Invalid, Missing}
import memory
import pog

pub type Setting {
  Hindsight(url: String, key: String)
  /// The PostgreSQL of the hub, with the two model servers.
  Postgres(embeddings_url: String, reranker_url: String)
}

const engine_name = "KUMOREN_MEMORY_ENGINE"

const url_name = "KUMOREN_HINDSIGHT_URL"

const key_name = "KUMOREN_HINDSIGHT_KEY"

const embeddings_name = "KUMOREN_EMBEDDINGS_URL"

const reranker_name = "KUMOREN_RERANKER_URL"

const key_minimum = 32

/// Whoever has one of these must not have the key too, or the other way round.
const other_secrets = [
  "KUMOREN_TOKEN", "KUMOREN_ENGINE_TOKEN", "KUMOREN_TURN_KEY",
  "KUMOREN_TURN_KEY_OTHER", "LAUNCHER_TOKEN", "KUMOREN_MODEL_KEY",
  "KUMOREN_MCP_SECRET", "KUMOREN_MATTERMOST_TOKEN", "KUMOREN_OIDC_CLIENT_SECRET",
  "KUMOREN_GRANT_SECRET", "KUMOREN_S3_ACCESS_KEY", "KUMOREN_S3_SECRET_KEY",
  "KUMOREN_S3_OLD_ACCESS_KEY", "KUMOREN_S3_OLD_SECRET_KEY",
]

/// The longest that a person waits for the engine.
const search_timeout_ms = 10_000

/// Nothing set means no search. With a part of the settings of the chosen engine
/// the hub does not start. The addresses of the models may stay set for another
/// engine, so that one setting changes it. An empty value counts as not set,
/// because Compose passes those.
pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Option(Setting), Problem) {
  let value = fn(name) { get(name) |> result.unwrap("") }
  let key = value(key_name)
  use _ <- result.try(
    list.try_each([embeddings_name, reranker_name], fn(name) {
      case value(name) {
        "" -> Ok(Nil)
        url -> base_url.check(url, or: Invalid(name))
      }
    }),
  )
  case value(engine_name), value(url_name) {
    "postgres", _ ->
      case value(embeddings_name), value(reranker_name) {
        "", _ -> Error(Missing(embeddings_name))
        _, "" -> Error(Missing(reranker_name))
        embeddings, reranker -> Ok(Some(Postgres(embeddings, reranker)))
      }
    "", "" if key == "" -> Ok(None)
    "", _ | "hindsight", _ -> hindsight(value) |> result.map(Some)
    _, _ -> Error(Invalid(engine_name))
  }
}

/// The engines that the settings still reach besides the chosen one, for the
/// command to clear: one holds texts until it is. `Error`: set, but wrong. The
/// vectors of `postgres` are not named, every build empties them.
pub fn others(
  get: fn(String) -> Result(String, Nil),
  chosen: Setting,
) -> List(Result(Setting, String)) {
  let value = fn(name) { get(name) |> result.unwrap("") }
  case chosen {
    Hindsight(..) -> []
    Postgres(..) ->
      case value(url_name), value(key_name) {
        "", "" -> []
        _, _ -> [hindsight(value) |> result.map_error(said)]
      }
  }
}

fn hindsight(value: fn(String) -> String) -> Result(Setting, Problem) {
  let url = value(url_name)
  let key = value(key_name)
  use <- bool.guard(when: url == "", return: Error(Missing(url_name)))
  use _ <- result.try(base_url.check(url, or: Invalid(url_name)))
  use <- bool.guard(when: key == "", return: Error(Missing(key_name)))
  case is_key(key) && !list.contains(list.map(other_secrets, value), key) {
    True -> Ok(Hindsight(url:, key:))
    False -> Error(Invalid(key_name))
  }
}

/// For a command that needs the engine and no other setting.
pub fn required(
  get: fn(String) -> Result(String, Nil),
) -> Result(Setting, String) {
  case read(get) {
    Ok(Some(setting)) -> Ok(setting)
    Ok(None) ->
      Error("there is no search engine: " <> url_name <> " is not set")
    Error(problem) -> Error(said(problem))
  }
}

fn said(problem: Problem) -> String {
  case problem {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) | company.Served(name:) -> name <> " has an invalid value"
  }
}

/// Printable ASCII without spaces: anything else could add a header.
fn is_key(key: String) -> Bool {
  string.length(key) >= key_minimum
  && list.all(string.to_utf_codepoints(key), fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    code > 32 && code < 127
  })
}

/// `db` is where the engine `postgres` keeps its index.
pub fn engine(setting: Setting, db: pog.Connection) -> memory.Engine {
  case setting {
    Hindsight(url:, key:) ->
      memory.hindsight(url:, key:, timeout_ms: search_timeout_ms)
    Postgres(embeddings_url:, reranker_url:) ->
      memory.postgres_engine(
        db,
        embeddings_url:,
        reranker_url:,
        timeout_ms: search_timeout_ms,
      )
  }
}
