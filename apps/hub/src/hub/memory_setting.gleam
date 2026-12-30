//// Which engine searches the memory records. `hub/config` reads the environment
//// and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/base_url
import hub/company.{type Problem, Invalid, Missing}
import hub/model_setting
import memory
import pog

type Get =
  fn(String) -> Option(String)

type HindsightMode {
  Legacy
  Personal
}

/// The chosen engine and how to reach it.
pub type Setting {
  Hindsight(url: String, key: String)
  HindsightPersonal(url: String, key: String)
  /// The PostgreSQL of the hub, with the two model servers.
  Postgres(embeddings_url: String, reranker_url: String)
}

/// Why a command that needs an engine has none.
pub type NotChosen {
  NothingSet
  Wrong(Problem)
}

const engine_name = "KUMONREN_MEMORY_ENGINE"

const url_name = "KUMONREN_HINDSIGHT_URL"

const key_name = "KUMONREN_HINDSIGHT_KEY"

const local_http_name = "KUMONREN_HINDSIGHT_LOCAL_HTTP"

const embeddings_name = "KUMONREN_EMBEDDINGS_URL"

const reranker_name = "KUMONREN_RERANKER_URL"

const key_minimum = 32

/// Whoever has one of these must not have the key too, or the other way round.
const other_secrets = [
  "KUMONREN_TOKEN", "KUMONREN_ENGINE_TOKEN", "KUMONREN_TURN_KEY",
  "KUMONREN_TURN_KEY_OTHER", "LAUNCHER_TOKEN", "KUMONREN_MODEL_KEY",
  "KUMONREN_MCP_SECRET", "KUMONREN_MCP_SECRET_PREVIOUS",
  "KUMONREN_MATTERMOST_TOKEN", "KUMONREN_SLACK_APP_TOKEN",
  "KUMONREN_SLACK_BOT_TOKEN", "KUMONREN_TELEGRAM_TOKEN",
  "KUMONREN_DISCORD_TOKEN", "KUMONREN_TEAMS_APP_PASSWORD",
  "KUMONREN_OIDC_CLIENT_SECRET", "KUMONREN_GRANT_SECRET",
  "KUMONREN_S3_ACCESS_KEY", "KUMONREN_S3_SECRET_KEY",
  "KUMONREN_S3_OLD_ACCESS_KEY", "KUMONREN_S3_OLD_SECRET_KEY",
  "KUMONREN_TRANSCRIPTION_KEY",
]

/// The longest that a person waits for the engine.
const search_timeout_ms = 10_000

/// Nothing set means word search. With a part of the settings of the chosen engine
/// the hub does not start. The addresses of the models may stay set for another
/// engine, so that one setting changes it. An empty value counts as not set,
/// because Compose passes those.
pub fn read(get: Get) -> Result(Option(Setting), Problem) {
  let value = value(get, _)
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
    "", _ | "hindsight", _ -> hindsight(value, Legacy) |> result.map(Some)
    "hindsight-personal", _ -> hindsight(value, Personal) |> result.map(Some)
    _, _ -> Error(Invalid(engine_name))
  }
}

/// Keeps the legacy cleanup when switching to Postgres. Shared credentials do
/// not establish that another bank was used; personal bank cleanup is explicit.
pub fn others(get: Get, chosen: Setting) -> List(Result(Setting, Problem)) {
  let value = value(get, _)
  case chosen {
    Hindsight(..) | HindsightPersonal(..) -> []
    Postgres(..) ->
      case value(url_name), value(key_name) {
        "", "" -> []
        _, _ -> [hindsight(value, Legacy)]
      }
  }
}

fn hindsight(
  value: fn(String) -> String,
  mode: HindsightMode,
) -> Result(Setting, Problem) {
  let url = value(url_name)
  let key = value(key_name)
  use <- bool.guard(when: url == "", return: Error(Missing(url_name)))
  use base <- result.try(base_url.parse(url, or: Invalid(url_name)))
  let allowed = case mode, base.scheme {
    Legacy, http.Http | Legacy, http.Https | Personal, http.Https -> True
    Personal, http.Http ->
      value(local_http_name) == "true"
      && { base.host == "127.0.0.1" || url == "http://hindsight:8888" }
  }
  use <- bool.guard(when: !allowed, return: Error(Invalid(url_name)))
  use <- bool.guard(when: key == "", return: Error(Missing(key_name)))
  use prefixes <- result.try(model_setting.additional_prefixes(value))
  let shared =
    list.any(other_secrets, fn(name) { value(name) == key })
    || list.any(prefixes, fn(prefix) { value(prefix <> "MODEL_KEY") == key })
  case is_key(key) && !shared, mode {
    True, Legacy -> Ok(Hindsight(url:, key:))
    True, Personal -> Ok(HindsightPersonal(url:, key:))
    False, Legacy | False, Personal -> Error(Invalid(key_name))
  }
}

/// For a command that needs the engine and no other setting.
pub fn required(get: Get) -> Result(Setting, NotChosen) {
  case read(get) {
    Ok(Some(setting)) -> Ok(setting)
    Ok(None) -> Error(NothingSet)
    Error(problem) -> Error(Wrong(problem))
  }
}

/// For the terminal.
pub fn not_chosen_to_string(reason: NotChosen) -> String {
  case reason {
    NothingSet -> "there is no search engine: " <> url_name <> " is not set"
    Wrong(problem) -> problem_to_string(problem)
  }
}

/// For the terminal. The value is not told.
pub fn problem_to_string(problem: Problem) -> String {
  case problem {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) | company.Served(name:) -> name <> " has an invalid value"
  }
}

/// An empty value counts as not set.
fn value(get: Get, name: String) -> String {
  get(name) |> option.unwrap("")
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
pub fn engine(setting: Setting, database: pog.Connection) -> memory.Engine {
  case setting {
    Hindsight(url:, key:) ->
      memory.hindsight(url:, key:, timeout_ms: search_timeout_ms)
    HindsightPersonal(url:, key:) ->
      memory.hindsight_personal(url:, key:, timeout_ms: search_timeout_ms)
    Postgres(embeddings_url:, reranker_url:) ->
      memory.postgres_engine(
        database,
        embeddings_url:,
        reranker_url:,
        timeout_ms: search_timeout_ms,
      )
  }
}
