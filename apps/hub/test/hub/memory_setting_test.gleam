//// Which search engine the settings choose.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/config.{Invalid, Missing}
import hub/memory_setting.{Hindsight, Postgres}
import hub/support

const engine = "KUMONREN_MEMORY_ENGINE"

const url = "KUMONREN_HINDSIGHT_URL"

const key = "KUMONREN_HINDSIGHT_KEY"

const local_http = "KUMONREN_HINDSIGHT_LOCAL_HTTP"

const embeddings_url = "KUMONREN_EMBEDDINGS_URL"

const reranker_url = "KUMONREN_RERANKER_URL"

const address = "http://hindsight:8888"

const embeddings = "http://embeddings:80"

const reranker = "http://reranker:80"

const secret = "a-test-word-a-test-word-a-test-word-a"

fn read(
  values: List(#(String, String)),
) -> Result(Option(memory_setting.Setting), config.ConfigError) {
  let values = dict.from_list(list.append(support.settings(), values))
  case config.read(support.reader(values)) {
    Ok(config) -> Ok(config.memory)
    Error(error) -> Error(error)
  }
}

pub fn without_settings_nobody_searches_test() -> Nil {
  assert read([]) == Ok(None)
  // Compose passes an unset variable as an empty one.
  assert read([#(engine, ""), #(url, ""), #(key, "")]) == Ok(None)
}

pub fn an_address_chooses_hindsight_test() -> Nil {
  let chosen = Ok(Some(Hindsight(address, secret)))
  assert read([#(url, address), #(key, secret)]) == chosen
  assert read([#(engine, ""), #(url, address), #(key, secret)]) == chosen
  assert read([#(engine, "hindsight"), #(url, address), #(key, secret)])
    == chosen
}

pub fn personal_hindsight_requires_explicit_opt_in_test() -> Nil {
  let hosted = "https://memory.example"
  let credentials = [#(url, hosted), #(key, secret)]
  let personal = #(engine, "hindsight-personal")
  let assert Ok(Some(chosen)) = read([personal, ..credentials])
  assert read(credentials) != Ok(Some(chosen))
  assert read([personal]) == Error(Missing(url))
  assert read([personal, #(url, hosted)]) == Error(Missing(key))
  assert read([personal, #(url, hosted), #(key, "short")])
    == Error(Invalid(key))
  assert memory_setting.others(
      support.reader(dict.from_list(credentials)),
      chosen,
    )
    == []
}

pub fn personal_hindsight_http_requires_the_flag_even_on_local_addresses_test() -> Nil {
  use local <- list.each([address, "http://127.0.0.1:8123"])
  let settings = [
    #(engine, "hindsight-personal"),
    #(url, local),
    #(key, secret),
  ]
  assert read(settings) == Error(Invalid(url))
  assert read([#(local_http, "false"), ..settings]) == Error(Invalid(url))
  assert read([#(local_http, "1"), ..settings]) == Error(Invalid(url))
  assert read([#(local_http, "true"), ..settings])
    == Ok(Some(memory_setting.HindsightPersonal(local, secret)))
}

pub fn personal_hindsight_http_flag_cannot_enable_unrelated_hosts_test() -> Nil {
  use remote <- list.each([
    "http://memory.example",
    "http://localhost:8123",
    "http://127.0.0.2:8123",
    "http://[::1]:8123",
    "http://127.0.0.1.example:8123",
    "http://127.0.0.1@memory.example",
    "http://hindsight:8889",
    address <> "/service",
  ])
  assert read([
      #(engine, "hindsight-personal"),
      #(url, remote),
      #(key, secret),
      #(local_http, "true"),
    ])
    == Error(Invalid(url))
}

/// Half of the settings would leave the hub without a search in silence.
pub fn a_part_of_the_settings_stops_the_hub_test() -> Nil {
  assert read([#(engine, "hindsight")]) == Error(Missing(url))
  assert read([#(engine, "hindsight"), #(url, ""), #(key, secret)])
    == Error(Missing(url))
  assert read([#(key, secret)]) == Error(Missing(url))
  assert read([#(url, address)]) == Error(Missing(key))
  assert read([#(engine, "elastic"), #(url, address), #(key, secret)])
    == Error(Invalid(engine))
  assert read([#(engine, "none")]) == Error(Invalid(engine))
}

pub fn a_wrong_address_or_key_stops_the_hub_test() -> Nil {
  list.each(
    [
      "hindsight:8888",
      "ftp://hindsight",
      "http://",
      address <> "/",
      address <> "?bank=1",
      address <> "#a",
    ],
    fn(value) {
      assert read([#(url, value), #(key, secret)]) == Error(Invalid(url))
    },
  )
  use value <- list.each([
    string.repeat("a", 31),
    secret <> "\r\nx-other: 1",
    support.access_token,
    support.engine_token,
    string.repeat("k", 32),
  ])
  assert read([#(url, address), #(key, value)]) == Error(Invalid(key))
}

pub fn the_key_is_no_other_secret_test() -> Nil {
  use other <- list.each([
    "KUMONREN_TURN_KEY_OTHER", "LAUNCHER_TOKEN", "KUMONREN_MODEL_KEY",
    "KUMONREN_MCP_SECRET_PREVIOUS",
  ])
  assert read([#(url, address), #(key, secret), #(other, secret)])
    == Error(Invalid(key))
}

pub fn hindsight_cannot_reuse_a_bucket_key_test() -> Nil {
  let bucket_prefix = "KUMONREN_S3_"
  use other <- list.each([
    bucket_prefix <> "ACCESS_KEY",
    bucket_prefix <> "SECRET_KEY",
    bucket_prefix <> "OLD_ACCESS_KEY",
    bucket_prefix <> "OLD_SECRET_KEY",
  ])
  let values =
    dict.from_list([#(url, address), #(key, secret), #(other, secret)])
  assert memory_setting.read(support.reader(values))
    == Error(company.Invalid(key))
}

pub fn postgres_needs_the_addresses_of_both_models_test() -> Nil {
  let chosen = Ok(Some(Postgres(embeddings, reranker)))
  let models = [#(embeddings_url, embeddings), #(reranker_url, reranker)]
  assert read([#(engine, "postgres"), ..models]) == chosen
  // One setting changes the engine: the other addresses may stay.
  assert read([#(engine, "postgres"), #(url, address), #(key, secret), ..models])
    == chosen
  assert read([#(url, address), #(key, secret), ..models])
    == Ok(Some(Hindsight(address, secret)))
  assert read(models) == Ok(None)

  assert read([#(engine, "postgres")]) == Error(Missing(embeddings_url))
  assert read([#(engine, "postgres"), #(embeddings_url, embeddings)])
    == Error(Missing(reranker_url))
  assert read([#(engine, "postgres"), #(reranker_url, reranker)])
    == Error(Missing(embeddings_url))
}

pub fn a_wrong_address_of_a_model_stops_the_hub_test() -> Nil {
  use name <- list.each([embeddings_url, reranker_url])
  use chosen <- list.each(["", "hindsight", "postgres"])
  use value <- list.each(["embeddings:80", "http://embeddings/"])
  let other = case name == embeddings_url {
    True -> #(reranker_url, reranker)
    False -> #(embeddings_url, embeddings)
  }
  assert read([
      #(engine, chosen),
      #(url, address),
      #(key, secret),
      #(name, value),
      other,
    ])
    == Error(Invalid(name))
}

/// Without the rest of a sign-in the hub refuses this one before the key.
pub fn the_key_is_not_the_secret_of_grants_test() -> Nil {
  let values =
    dict.from_list([
      #(url, address),
      #(key, secret),
      #("KUMONREN_GRANT_SECRET", secret),
    ])
  assert memory_setting.read(support.reader(values))
    == Error(company.Invalid(key))
}

/// What the command has to clear besides the chosen engine.
pub fn the_engine_that_was_left_is_named_while_it_is_set_test() -> Nil {
  let others = fn(values, chosen) {
    memory_setting.others(support.reader(dict.from_list(values)), chosen)
    |> list.map(result.map_error(_, memory_setting.problem_to_string))
  }
  let postgres = Postgres(embeddings, reranker)
  let hindsight = Hindsight(address, secret)
  let both = [#(url, address), #(key, secret)]
  assert others(both, postgres) == [Ok(hindsight)]
  assert others([], postgres) == []
  assert others([#(url, ""), #(key, "")], postgres) == []
  // The vectors are emptied by the build itself.
  assert others(both, hindsight) == []
  assert others([#(url, address)], postgres) == [Error(key <> " is not set")]
  assert others([#(key, secret)], postgres) == [Error(url <> " is not set")]
  assert others([#(url, "hindsight:8888"), #(key, secret)], postgres)
    == [Error(url <> " has an invalid value")]
  assert others([#(url, address), #(key, "short")], postgres)
    == [Error(key <> " has an invalid value")]
}
