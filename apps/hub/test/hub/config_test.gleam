import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/autonomy
import hub/config.{Invalid, Missing}
import hub/model_profile.{Free, Guided}
import hub/support
import hub/traces/settings.{Settings, TextsLeftOut, TextsSent}
import models

fn read(
  values: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let values = dict.from_list(values)
  config.read(support.reader(values))
}

/// The settings with one of them changed.
fn with(
  name: String,
  value: String,
) -> Result(config.Config, config.ConfigError) {
  read(list.append(support.settings(), [#(name, value)]))
}

pub fn hub_listens_only_locally_by_default_test() -> Nil {
  let assert Ok(config) = read(support.settings())
  assert config.bind == "127.0.0.1"
  assert config.port == 4000
  assert config.turn_seconds == 900
  assert config.claim_seconds == 20
  assert config.turns_per_person == 10
  assert config.turn_request_limit == 12
  assert config.input_tokens == 99_000
}

pub fn keys_model_price_and_limits_have_no_default_test() -> Nil {
  use name <- list.each([
    "DATABASE_URL", "KUMOREN_TOKEN", "KUMOREN_ENGINE_TOKEN", "KUMOREN_TURN_KEY",
    "KUMOREN_MODEL", "KUMOREN_MODEL_PROFILE", "KUMOREN_PRICE_VERSION",
    "KUMOREN_INPUT_PRICE", "KUMOREN_OUTPUT_PRICE", "KUMOREN_MAX_OUTPUT_TOKENS",
    "KUMOREN_CONTEXT_TOKENS", "KUMOREN_BUDGET_MICRO", "KUMOREN_TURN_LIMIT_MICRO",
    "KUMOREN_TURN_REQUEST_LIMIT", "KUMOREN_MODEL_URL", "KUMOREN_MODEL_KEY",
    "KUMOREN_MODEL_TIMEOUT_SECONDS", "KUMOREN_S3_URL", "KUMOREN_S3_REGION",
    "KUMOREN_S3_BUCKET", "KUMOREN_S3_ACCESS_KEY", "KUMOREN_S3_SECRET_KEY",
  ])
  let rest = list.filter(support.settings(), fn(entry) { entry.0 != name })
  assert read(rest) == Error(Missing(name))
}

pub fn the_model_profile_is_free_or_guided_test() -> Nil {
  let name = "KUMOREN_MODEL_PROFILE"
  let assert Ok(free) = with(name, "free")
  assert free.model_profile == Free
  let assert Ok(guided) = with(name, "guided")
  assert guided.model_profile == Guided
  use value <- list.each(["", "Free", "strict"])
  assert with(name, value) == Error(Invalid(name))
}

pub fn a_bucket_that_no_server_could_have_is_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMOREN_S3_URL", "s3.example.com"),
    #("KUMOREN_S3_REGION", ""),
    #("KUMOREN_S3_BUCKET", "a/b"),
    #("KUMOREN_S3_ACCESS_KEY", ""),
    #("KUMOREN_S3_SECRET_KEY", ""),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn an_earlier_bucket_is_whole_or_absent_test() -> Nil {
  let assert Ok(_) = with("KUMOREN_S3_OLD_URL", "")
  let url = #("KUMOREN_S3_OLD_URL", "http://garage:3900")
  assert read([url, ..support.settings()])
    == Error(Missing("KUMOREN_S3_OLD_REGION"))
  let settings = [
    url,
    #("KUMOREN_S3_OLD_REGION", "garage"),
    #("KUMOREN_S3_OLD_BUCKET", "kumoren"),
    #("KUMOREN_S3_OLD_ACCESS_KEY", "key"),
    #("KUMOREN_S3_OLD_SECRET_KEY", "secret"),
    ..support.settings()
  ]
  let assert Ok(_) = read(settings)
  assert read(list.append(settings, [#("KUMOREN_S3_OLD_URL", "garage")]))
    == Error(Invalid("KUMOREN_S3_OLD_URL"))
}

pub fn short_secrets_are_refused_test() -> Nil {
  use name <- list.each([
    "KUMOREN_TOKEN", "KUMOREN_ENGINE_TOKEN", "KUMOREN_TURN_KEY",
  ])
  assert with(name, "secret") == Error(Invalid(name))
}

pub fn the_engine_does_not_share_the_token_of_the_user_test() -> Nil {
  assert with("KUMOREN_ENGINE_TOKEN", support.access_token)
    == Error(Invalid("KUMOREN_ENGINE_TOKEN"))
}

pub fn the_turn_key_is_no_bearer_token_test() -> Nil {
  use token <- list.each([support.access_token, support.engine_token])
  assert with("KUMOREN_TURN_KEY", token) == Error(Invalid("KUMOREN_TURN_KEY"))
}

pub fn another_turn_key_is_optional_and_a_secret_of_its_own_test() -> Nil {
  let name = "KUMOREN_TURN_KEY_OTHER"
  let assert Ok(config) = read(support.settings())
  let assert Ok(empty) = with(name, "")
  assert empty.turn_key == config.turn_key
  let other = string.repeat("o", 32)
  let assert Ok(changed) = with(name, other)
  assert changed.turn_key != config.turn_key
  let repeated = [#(name, other), #("KUMOREN_MODEL_KEY", other)]
  assert read(list.append(support.settings(), repeated))
    == Error(Invalid("KUMOREN_MODEL_KEY"))
  use value <- list.each([
    "short",
    support.access_token,
    support.engine_token,
    string.repeat("k", 32),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn the_key_of_the_provider_is_its_own_secret_test() -> Nil {
  assert with("KUMOREN_MODEL_KEY", support.engine_token)
    == Error(Invalid("KUMOREN_MODEL_KEY"))
}

pub fn an_unusable_provider_is_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMOREN_MODEL_URL", "ftp://provider/v1"),
    #("KUMOREN_MODEL_URL", "http://provider/v1?key=1"),
    #("KUMOREN_MODEL_URL", "http://[::1]:4000/v1"),
    #("KUMOREN_MODEL_URL", "http://provider:99999/v1"),
    #("KUMOREN_MODEL_KEY", "a\r\nx-other: 1"),
    #("KUMOREN_MODEL_TIMEOUT_SECONDS", "601"),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn a_claim_lasts_from_three_seconds_to_fifteen_minutes_test() -> Nil {
  use #(value, seconds) <- list.each([#("3", 3), #("900", 900)])
  let assert Ok(config) = with("KUMOREN_CLAIM_SECONDS", value)
  assert config.claim_seconds == seconds
}

pub fn the_connections_have_a_default_and_limits_test() -> Nil {
  let name = "KUMOREN_DATABASE_CONNECTIONS"
  let assert Ok(unset) = read(support.settings())
  assert unset.database_connections == 20
  list.each([#("1", 1), #("200", 200)], fn(set) {
    let assert Ok(config) = with(name, set.0)
    assert config.database_connections == set.1
  })
  use value <- list.each(["", "0", "-1", "201", "2.5", "many"])
  assert with(name, value) == Error(Invalid(name))
}

pub fn the_installation_says_how_many_turns_a_person_has_at_once_test() -> Nil {
  use #(value, number) <- list.each([#("1", 1), #("100", 100)])
  let assert Ok(config) = with("KUMOREN_TURNS_PER_PERSON", value)
  assert config.turns_per_person == number
}

pub fn broken_numbers_are_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("PORT", "http"),
    #("KUMOREN_INPUT_PRICE", "0"),
    #("KUMOREN_OUTPUT_PRICE", "-1"),
    #("KUMOREN_BUDGET_MICRO", "1.5"),
    #("KUMOREN_TURN_SECONDS", "901"),
    #("KUMOREN_CLAIM_SECONDS", "2"),
    #("KUMOREN_CLAIM_SECONDS", "901"),
    #("KUMOREN_CLAIM_SECONDS", "one"),
    #("KUMOREN_TURNS_PER_PERSON", "0"),
    #("KUMOREN_TURNS_PER_PERSON", "101"),
    #("KUMOREN_TURN_REQUEST_LIMIT", "0"),
    #("KUMOREN_CONTEXT_TOKENS", "9191"),
    #("KUMOREN_CONTEXT_TOKENS", "450001"),
  ])
  assert with(name, value) == Error(Invalid(name))
}

/// With a limit below the price of one request every turn would fail.
pub fn a_limit_pays_for_at_least_one_model_request_test() -> Nil {
  let assert Ok(config) = read(support.settings())
  assert config.report_files == []
  assert config.launcher == None
  let needed = models.smallest_request_micro(config.route)
  use name <- list.each(["KUMOREN_BUDGET_MICRO", "KUMOREN_TURN_LIMIT_MICRO"])
  let assert Ok(_) = with(name, int.to_string(needed))
  let refused = config.TooLow(name:, needed:)
  assert with(name, int.to_string(needed - 1)) == Error(refused)
  assert config.describe(refused)
    == name
    <> " is too low for any turn: one model request may cost "
    <> int.to_string(needed)
    <> " microdollars"
}

pub fn no_user_engine_or_signing_secret_can_authorize_the_launcher_test() -> Nil {
  use secret <- list.each([
    support.access_token,
    support.engine_token,
    "kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk",
  ])
  let values = [
    #("KUMOREN_LAUNCHER_URL", "http://launcher:4001"),
    #("LAUNCHER_TOKEN", secret),
    ..support.settings()
  ]
  assert read(values) == Error(Invalid("LAUNCHER_TOKEN"))
}

pub fn the_launcher_token_is_not_sent_to_the_provider_test() -> Nil {
  let secret = "launcher-0123456789abcdef0123456789abcdef"
  let values =
    list.append(support.settings(), [
      #("KUMOREN_LAUNCHER_URL", "http://launcher:4001"),
      #("LAUNCHER_TOKEN", secret),
      #("KUMOREN_MODEL_KEY", secret),
    ])
  assert read(values) == Error(Invalid("KUMOREN_MODEL_KEY"))
}

pub fn launcher_requires_a_base_url_and_a_secret_test() -> Nil {
  let url = "KUMOREN_LAUNCHER_URL"
  let token = "LAUNCHER_TOKEN"
  let base = "http://launcher:4001"
  assert with(url, base) == Error(Missing(token))
  assert read([#(url, base), #(token, "short"), ..support.settings()])
    == Error(Invalid(token))
  let assert Ok(_) = with(token, "unused")
  use bad <- list.each([
    "not a URL",
    "ftp://launcher",
    base <> "/",
    base <> "?a=b",
    base <> "#fragment",
  ])
  assert with(url, bad) == Error(Invalid(url))
}

pub fn an_agent_is_fully_autonomous_unless_the_company_says_less_test() -> Nil {
  let name = "KUMOREN_AUTONOMY"
  let assert Ok(unset) =
    list.filter(support.settings(), fn(setting) { setting.0 != name })
    |> read
  assert unset.autonomy == autonomy.Full
  list.each(
    [
      #("full", autonomy.Full),
      #("reversible", autonomy.Reversible),
      #("read", autonomy.Read),
    ],
    fn(level) {
      let assert Ok(config) = with(name, level.0)
      assert config.autonomy == level.1
      assert autonomy.text(level.1) == level.0
    },
  )
  // A typing error stops the hub: it neither asks less nor more than was meant.
  use wrong <- list.each(["", "Full", "none", "reversible "])
  assert with(name, wrong) == Error(Invalid(name))
}

pub fn the_receiver_and_the_approval_time_are_checked_test() -> Nil {
  let read = fn(extra) {
    let values = dict.from_list(list.append(support.settings(), extra))
    config.read(support.reader(values))
  }
  let assert Ok(config) = read([])
  assert config.send_url == None
  assert config.approval_seconds == 3600
  let assert Ok(config) =
    read([
      #("KUMOREN_SEND_URL", "http://receiver:8080/send"),
      #("KUMOREN_APPROVAL_SECONDS", "60"),
    ])
  assert config.send_url == Some("http://receiver:8080/send")
  assert config.approval_seconds == 60
  // Compose passes an unset variable as an empty one.
  let assert Ok(config) = read([#("KUMOREN_SEND_URL", "")])
  assert config.send_url == None
  assert read([#("KUMOREN_SEND_URL", "receiver")])
    == Error(config.Invalid("KUMOREN_SEND_URL"))
  list.each(["0", "604801", "an hour"], fn(value) {
    assert read([#("KUMOREN_APPROVAL_SECONDS", value)])
      == Error(config.Invalid("KUMOREN_APPROVAL_SECONDS"))
  })
}

pub fn images_are_off_until_their_tokens_are_set_test() -> Nil {
  let name = "KUMOREN_MODEL_IMAGE_TOKENS"
  let tokens = fn(config: config.Config) { models.image_tokens(config.route) }
  let assert Ok(unset) = read(support.settings())
  assert tokens(unset) == 0
  // Compose passes an unset variable as an empty one.
  list.each([#("", 0), #("0", 0), #("1500", 1500), #("24750", 24_750)], fn(set) {
    let assert Ok(config) = with(name, set.0)
    assert tokens(config) == set.1
  })
  // One image takes at most a quarter of the input, here of 99 000 tokens.
  use value <- list.each(["-1", "many", "1.5", "24751"])
  assert with(name, value) == Error(Invalid(name))
}

pub fn traces_go_out_only_with_an_address_and_texts_only_when_on_test() -> Nil {
  let url = "KUMOREN_TRACES_URL"
  let texts = "KUMOREN_TRACES_TEXTS"
  let address = "http://collector:4318/v1/traces"
  let traces = fn(extra) {
    read(list.append(support.settings(), extra))
    |> result.map(fn(config) { config.traces })
  }
  assert traces([]) == Ok(None)
  // Compose passes an unset variable as an empty one.
  assert traces([#(url, ""), #(texts, "")]) == Ok(None)
  assert traces([#(texts, "on")]) == Ok(None)
  assert traces([#(url, address)]) == Ok(Some(Settings(address, TextsLeftOut)))
  list.each(
    [#("", TextsLeftOut), #("off", TextsLeftOut), #("on", TextsSent)],
    fn(set) {
      assert traces([#(url, address), #(texts, set.0)])
        == Ok(Some(Settings(address, set.1)))
    },
  )
  list.each(["collector:4318", "ftp://collector", address <> "?a=b"], fn(bad) {
    assert traces([#(url, bad)]) == Error(Invalid(url))
  })
  // A wrong word is an error also while nothing is sent.
  use bad <- list.each(["true", "ON", "1", " on"])
  assert traces([#(texts, bad)]) == Error(Invalid(texts))
  assert traces([#(url, address), #(texts, bad)]) == Error(Invalid(texts))
}

pub fn marks_for_the_prompt_cache_need_both_of_its_prices_test() -> Nil {
  let mode = "KUMOREN_PROMPT_CACHE"
  let cached = "KUMOREN_CACHED_INPUT_PRICE"
  let written = "KUMOREN_CACHE_WRITE_PRICE"
  let assert Ok(_) = with(mode, "")
  let assert Ok(_) = with(cached, "1")
  assert with(mode, "always") == Error(Invalid(mode))
  assert with(cached, "0") == Error(Invalid(cached))
  assert with(written, "cheap") == Error(Invalid(written))
  assert with(mode, "cache_control") == Error(Invalid(cached))
}

/// A part of them would leave the hub without servers in silence.
pub fn the_settings_of_mcp_servers_come_together_test() -> Nil {
  let settings = [
    #("KUMOREN_MCP_CERTIFICATES", "/certificates"),
    #("KUMOREN_MCP_SECRET", string.repeat("m", 32)),
    #("KUMOREN_MCP_GATEWAY_CONFIG", "/gateway/config.json"),
    #("KUMOREN_MCP_HOST", "hub"),
    #("KUMOREN_MCP_GATEWAY_URL", "http://mcp-gateway:3000"),
  ]
  let with = fn(mcp) { read(list.append(support.settings(), mcp)) }
  let assert Ok(none) = with([])
  assert none.mcp == None
  let assert Ok(empty) =
    with(list.map(settings, fn(setting) { #(setting.0, "") }))
  assert empty.mcp == None
  let assert Ok(all) = with(settings)
  let assert Some(mcp) = all.mcp
  assert mcp.host == "hub"
  assert mcp.gateway_config == "/gateway/config.json"
  list.each(settings, fn(setting) {
    let rest = list.filter(settings, fn(other) { other != setting })
    assert with(rest) == Error(Missing(setting.0))
  })
  assert mcp.callback == None
  let public = [#("KUMOREN_PUBLIC_URL", "http://localhost:4000"), ..settings]
  let assert Ok(config.Config(mcp: Some(mcp), ..)) = with(public)
  assert mcp.callback == Some("http://localhost:4000/connections/callback/")
  let name = "KUMOREN_MCP_SECRET"
  let secret = fn(value) { with(list.append(settings, [#(name, value)])) }
  assert secret("short") == Error(Invalid(name))
  // The turn key: whoever has one of them must not have the other.
  assert secret(string.repeat("k", 32)) == Error(Invalid(name))
  let name = "KUMOREN_MCP_GATEWAY_URL"
  use url <- list.each(["mcp-gateway:3000", "http://mcp-gateway:3000/"])
  assert with(list.append(settings, [#(name, url)])) == Error(Invalid(name))
}

pub fn a_wrong_callback_path_is_named_at_the_start_test() -> Nil {
  let name = "KUMOREN_OIDC_CALLBACK_PATH"
  use #(path, message) <- list.each([
    #("callback", name <> " has an invalid value"),
    #("/login/company", name <> " is a path that the hub already serves"),
  ])
  let company = [
    #("KUMOREN_OIDC_ISSUER", "https://login.example"),
    #("KUMOREN_OIDC_CLIENT_ID", "kumoren"),
    #("KUMOREN_OIDC_CLIENT_SECRET", "client-secret"),
    #("KUMOREN_PUBLIC_URL", "https://hub.example"),
    #("KUMOREN_GRANT_SECRET", string.repeat("g", 32)),
    #(name, path),
  ]
  let assert Error(error) = read(list.append(support.settings(), company))
  assert config.describe(error) == message
}

/// Whoever holds one of the other secrets must not open the background grants.
pub fn the_grant_secret_is_a_secret_of_its_own_test() -> Nil {
  let name = "KUMOREN_GRANT_SECRET"
  let grant = string.repeat("g", 32)
  let company = [
    #("KUMOREN_OIDC_ISSUER", "https://login.example"),
    #("KUMOREN_OIDC_CLIENT_ID", "kumoren"),
    #("KUMOREN_OIDC_CLIENT_SECRET", "client-secret"),
    #("KUMOREN_PUBLIC_URL", "https://kumoren.example"),
    #(name, grant),
  ]
  let with = fn(more) {
    read(list.flatten([support.settings(), company, more]))
  }
  let assert Ok(config) = with([])
  let assert Some(found) = config.company
  assert found.grant_secret == grant
  list.each(
    [
      support.access_token,
      support.engine_token,
      string.repeat("k", 32),
    ],
    fn(other) {
      assert with([#(name, other)]) == Error(Invalid(name))
    },
  )
  let other = "KUMOREN_TURN_KEY_OTHER"
  assert with([#(other, grant)]) == Error(Invalid(name))
  let launcher = [#("KUMOREN_LAUNCHER_URL", "http://launcher:4001")]
  assert with([#("LAUNCHER_TOKEN", grant), ..launcher])
    == Error(Invalid("LAUNCHER_TOKEN"))
  assert with([#("KUMOREN_MODEL_KEY", grant)])
    == Error(Invalid("KUMOREN_MODEL_KEY"))
  assert with([
      #("KUMOREN_MCP_CERTIFICATES", "/certificates"),
      #("KUMOREN_MCP_SECRET", grant),
      #("KUMOREN_MCP_GATEWAY_CONFIG", "/gateway/config.json"),
      #("KUMOREN_MCP_HOST", "hub"),
      #("KUMOREN_MCP_GATEWAY_URL", "http://mcp-gateway:3000"),
    ])
    == Error(Invalid("KUMOREN_MCP_SECRET"))
}
