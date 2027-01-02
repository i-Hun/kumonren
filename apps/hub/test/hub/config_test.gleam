import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/autonomy
import hub/company
import hub/config.{Invalid, Missing}
import hub/mcp/settings as mcp_settings
import hub/model_profile.{Free, Guided}
import hub/model_setting
import hub/support
import hub/traces/settings.{Settings, TextsLeftOut, TextsSent}
import models

const ledger_maximum = 9_007_199_254_740_991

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

pub fn only_the_election_needs_a_direct_database_address_test() -> Nil {
  let assert Ok(single) = read(support.settings())
  assert single.direct_url == single.database_url
  let direct = "postgres://leader@primary/hub"
  let assert Ok(pooled) = with("DATABASE_DIRECT_URL", direct)
  assert pooled.direct_url == direct
  assert pooled.database_url == single.database_url
  assert with("DATABASE_DIRECT_URL", "")
    == Error(Missing("DATABASE_DIRECT_URL"))
}

pub fn stall_intervals_and_recoveries_are_bounded_test() -> Nil {
  use #(name, maximum) <- list.each([
    #("KUMONREN_STALL_WARN_SECONDS", "3601"),
    #("KUMONREN_STALL_GRACE_SECONDS", "3601"),
    #("KUMONREN_STALL_RECOVERIES", "6"),
  ])
  let assert Ok(_) = with(name, "1")
  use invalid <- list.each(["", "0", "-1", "1.5", maximum])
  assert with(name, invalid) == Error(config.Invalid(name))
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
  let bucket_prefix = "KUMONREN_S3_"
  use name <- list.each([
    "DATABASE_URL",
    "KUMONREN_TOKEN",
    "KUMONREN_ENGINE_TOKEN",
    "KUMONREN_TURN_KEY",
    "KUMONREN_MODEL",
    "KUMONREN_MODEL_PROFILE",
    "KUMONREN_PRICE_VERSION",
    "KUMONREN_INPUT_PRICE",
    "KUMONREN_OUTPUT_PRICE",
    "KUMONREN_MAX_OUTPUT_TOKENS",
    "KUMONREN_CONTEXT_TOKENS",
    "KUMONREN_BUDGET_MICRO",
    "KUMONREN_TURN_REQUEST_LIMIT",
    "KUMONREN_MODEL_URL",
    "KUMONREN_MODEL_KEY",
    "KUMONREN_MODEL_TIMEOUT_SECONDS",
    "KUMONREN_S3_URL",
    "KUMONREN_S3_REGION",
    bucket_prefix <> "BUCKET",
    bucket_prefix <> "ACCESS_KEY",
    bucket_prefix <> "SECRET_KEY",
  ])
  let rest = list.filter(support.settings(), fn(entry) { entry.0 != name })
  assert read(rest) == Error(Missing(name))
}

pub fn the_model_profile_is_free_or_guided_test() -> Nil {
  let name = "KUMONREN_MODEL_PROFILE"
  let assert Ok(free) = with(name, "free")
  assert free.model_profile == Free
  let assert Ok(guided) = with(name, "guided")
  assert guided.model_profile == Guided
  use value <- list.each(["", "Free", "strict"])
  assert with(name, value) == Error(Invalid(name))
}

pub fn a_bucket_that_no_server_could_have_is_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMONREN_S3_URL", "s3.example.com"),
    #("KUMONREN_S3_REGION", ""),
    #("KUMONREN_S3_BUCKET", "a/b"),
    #("KUMONREN_S3_ACCESS_KEY", ""),
    #("KUMONREN_S3_SECRET_KEY", ""),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn an_earlier_bucket_is_whole_or_absent_test() -> Nil {
  let assert Ok(_) = with("KUMONREN_S3_OLD_URL", "")
  let url = #("KUMONREN_S3_OLD_URL", "http://garage:3900")
  assert read([url, ..support.settings()])
    == Error(Missing("KUMONREN_S3_OLD_REGION"))
  let settings = [
    url,
    #("KUMONREN_S3_OLD_REGION", "garage"),
    #("KUMONREN_S3_OLD_BUCKET", "kumonren"),
    #("KUMONREN_S3_OLD_ACCESS_KEY", "key"),
    #("KUMONREN_S3_OLD_SECRET_KEY", "secret"),
    ..support.settings()
  ]
  let assert Ok(_) = read(settings)
  assert read(list.append(settings, [#("KUMONREN_S3_OLD_URL", "garage")]))
    == Error(Invalid("KUMONREN_S3_OLD_URL"))
}

pub fn short_secrets_are_refused_test() -> Nil {
  use name <- list.each([
    "KUMONREN_TOKEN", "KUMONREN_ENGINE_TOKEN", "KUMONREN_TURN_KEY",
  ])
  assert with(name, "secret") == Error(Invalid(name))
}

pub fn the_engine_does_not_share_the_token_of_the_user_test() -> Nil {
  assert with("KUMONREN_ENGINE_TOKEN", support.access_token)
    == Error(Invalid("KUMONREN_ENGINE_TOKEN"))
}

pub fn the_turn_key_is_no_bearer_token_test() -> Nil {
  use token <- list.each([support.access_token, support.engine_token])
  assert with("KUMONREN_TURN_KEY", token) == Error(Invalid("KUMONREN_TURN_KEY"))
}

pub fn another_turn_key_is_optional_and_a_secret_of_its_own_test() -> Nil {
  let name = "KUMONREN_TURN_KEY_OTHER"
  let assert Ok(config) = read(support.settings())
  let assert Ok(empty) = with(name, "")
  assert empty.turn_key == config.turn_key
  let other = string.repeat("o", 32)
  let assert Ok(changed) = with(name, other)
  assert changed.turn_key != config.turn_key
  let repeated = [#(name, other), #("KUMONREN_MODEL_KEY", other)]
  assert read(list.append(support.settings(), repeated))
    == Error(Invalid("KUMONREN_MODEL_KEY"))
  use value <- list.each([
    "short",
    support.access_token,
    support.engine_token,
    string.repeat("k", 32),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn the_key_of_the_provider_is_its_own_secret_test() -> Nil {
  assert with("KUMONREN_MODEL_KEY", support.engine_token)
    == Error(Invalid("KUMONREN_MODEL_KEY"))
}

pub fn an_unusable_provider_is_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMONREN_MODEL_URL", "ftp://provider/v1"),
    #("KUMONREN_MODEL_URL", "http://provider/v1?key=1"),
    #("KUMONREN_MODEL_URL", "http://[::1]:4000/v1"),
    #("KUMONREN_MODEL_URL", "http://provider:99999/v1"),
    #("KUMONREN_MODEL_KEY", "a\r\nx-other: 1"),
    #("KUMONREN_MODEL_TIMEOUT_SECONDS", "601"),
  ])
  assert with(name, value) == Error(Invalid(name))
}

pub fn a_claim_lasts_from_three_seconds_to_fifteen_minutes_test() -> Nil {
  use #(value, seconds) <- list.each([#("3", 3), #("900", 900)])
  let assert Ok(config) = with("KUMONREN_CLAIM_SECONDS", value)
  assert config.claim_seconds == seconds
}

pub fn the_connections_have_a_default_and_limits_test() -> Nil {
  let name = "KUMONREN_DATABASE_CONNECTIONS"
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
  let assert Ok(config) = with("KUMONREN_TURNS_PER_PERSON", value)
  assert config.turns_per_person == number
}

pub fn broken_numbers_are_refused_test() -> Nil {
  use #(name, value) <- list.each([
    #("PORT", "http"),
    #("KUMONREN_INPUT_PRICE", "0"),
    #("KUMONREN_OUTPUT_PRICE", "-1"),
    #("KUMONREN_BUDGET_MICRO", "1.5"),
    #("KUMONREN_TURN_SECONDS", "901"),
    #("KUMONREN_CLAIM_SECONDS", "2"),
    #("KUMONREN_CLAIM_SECONDS", "901"),
    #("KUMONREN_CLAIM_SECONDS", "one"),
    #("KUMONREN_TURNS_PER_PERSON", "0"),
    #("KUMONREN_TURNS_PER_PERSON", "101"),
    #("KUMONREN_TURN_REQUEST_LIMIT", "0"),
    #("KUMONREN_CONTEXT_TOKENS", "9191"),
    #("KUMONREN_CONTEXT_TOKENS", "450001"),
  ])
  assert with(name, value) == Error(Invalid(name))
}

/// Compose hands a setting over as empty when it is to have no value.
pub fn empty_report_settings_are_no_reports_test() -> Nil {
  let empty = [#("KUMONREN_REPORT_A", ""), #("KUMONREN_REPORT_B", "")]
  let assert Ok(config) = read(list.append(support.settings(), empty))
  assert config.report_files == []
}

/// With a limit below the price of one request every turn would fail.
pub fn a_limit_pays_for_at_least_one_model_request_test() -> Nil {
  let assert Ok(config) = read(support.settings())
  assert config.report_files == []
  assert config.launcher == None
  let needed = models.smallest_request_micro(config.route)
  use name <- list.each(["KUMONREN_BUDGET_MICRO", "KUMONREN_TURN_LIMIT_MICRO"])
  let assert Ok(_) = with(name, int.to_string(needed))
  let refused = config.TooLow(name:, needed:)
  assert with(name, int.to_string(needed - 1)) == Error(refused)
  assert config.describe(refused)
    == name
    <> " is too low for any turn: one model request may cost "
    <> int.to_string(needed)
    <> " microdollars"
    <> case name {
      "KUMONREN_TURN_LIMIT_MICRO" ->
        ". Raise it, or leave it empty: a turn then has no money limit"
      _ -> ""
    }
}

/// With ordinary prices one request reserves more than a tenth of a dollar.
pub fn a_turn_has_a_money_limit_only_where_one_is_written_test() -> Nil {
  let limit = "KUMONREN_TURN_LIMIT_MICRO"
  let ordinary =
    list.filter(support.settings(), fn(entry) { entry.0 != limit })
    |> list.append([
      #("KUMONREN_OUTPUT_PRICE", "15000000"),
      #("KUMONREN_MAX_OUTPUT_TOKENS", "8000"),
    ])
  // Compose passes an unset variable as an empty one.
  list.each([ordinary, list.append(ordinary, [#(limit, "")])], fn(settings) {
    let assert Ok(config) = read(settings)
    assert config.turn_limit_micro == model_setting.no_turn_limit
  })
  let assert Error(config.TooLow(name, _)) =
    read(list.append(ordinary, [#(limit, "100000")]))
  assert name == limit
  let assert Ok(config) = read(list.append(ordinary, [#(limit, "2000000")]))
  assert config.turn_limit_micro == 2_000_000
  use value <- list.each(["0", "-1", "two"])
  assert read(list.append(ordinary, [#(limit, value)])) == Error(Invalid(limit))
}

pub fn monetary_limits_fit_the_usage_ledger_test() -> Nil {
  use name <- list.each(["KUMONREN_BUDGET_MICRO", "KUMONREN_TURN_LIMIT_MICRO"])
  let assert Ok(_) = with(name, int.to_string(ledger_maximum))
  assert with(name, int.to_string(ledger_maximum + 1)) == Error(Invalid(name))
}

pub fn the_request_limit_fits_a_usage_reservation_test() -> Nil {
  let name = "KUMONREN_TURN_REQUEST_LIMIT"
  let assert Ok(_) = with(name, int.to_string(ledger_maximum))
  assert with(name, int.to_string(ledger_maximum + 1)) == Error(Invalid(name))
}

pub fn no_user_engine_or_signing_secret_can_authorize_the_launcher_test() -> Nil {
  use secret <- list.each([
    support.access_token,
    support.engine_token,
    "kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk",
  ])
  let values = [
    #("KUMONREN_LAUNCHER_URL", "http://launcher:4001"),
    #("LAUNCHER_TOKEN", secret),
    ..support.settings()
  ]
  assert read(values) == Error(Invalid("LAUNCHER_TOKEN"))
}

pub fn the_launcher_token_is_not_sent_to_the_provider_test() -> Nil {
  let secret = "launcher-0123456789abcdef0123456789abcdef"
  let values =
    list.append(support.settings(), [
      #("KUMONREN_LAUNCHER_URL", "http://launcher:4001"),
      #("LAUNCHER_TOKEN", secret),
      #("KUMONREN_MODEL_KEY", secret),
    ])
  assert read(values) == Error(Invalid("KUMONREN_MODEL_KEY"))
}

pub fn launcher_requires_a_base_url_and_a_secret_test() -> Nil {
  let url = "KUMONREN_LAUNCHER_URL"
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

pub fn new_addresses_are_refused_only_when_the_setting_says_so_test() -> Nil {
  let name = "KUMONREN_REFUSE_NEW_ADDRESSES"
  let said = fn(value) { mcp_settings.refuses_new_addresses(fn(_) { value }) }
  assert said(None) == Ok(False)
  assert said(Some("")) == Ok(False)
  assert said(Some("false")) == Ok(False)
  assert said(Some("true")) == Ok(True)
  assert said(Some("yes")) == Error(company.Invalid(name))
  // A wrong word stops the start, with or without MCP servers.
  assert with(name, "yes") == Error(Invalid(name))
}

pub fn an_agent_is_fully_autonomous_unless_the_company_says_less_test() -> Nil {
  let name = "KUMONREN_AUTONOMY"
  let assert Ok(unset) =
    list.filter(support.settings(), fn(setting) { setting.0 != name })
    |> read
  assert unset.autonomy == autonomy.Full
  list.each(
    [
      #("full", autonomy.Full),
      #("critical", autonomy.Critical),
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
      #("KUMONREN_SEND_URL", "http://receiver:8080/send"),
      #("KUMONREN_APPROVAL_SECONDS", "60"),
    ])
  assert config.send_url == Some("http://receiver:8080/send")
  assert config.approval_seconds == 60
  // Compose passes an unset variable as an empty one.
  let assert Ok(config) = read([#("KUMONREN_SEND_URL", "")])
  assert config.send_url == None
  assert read([#("KUMONREN_SEND_URL", "receiver")])
    == Error(config.Invalid("KUMONREN_SEND_URL"))
  list.each(["0", "604801", "an hour"], fn(value) {
    assert read([#("KUMONREN_APPROVAL_SECONDS", value)])
      == Error(config.Invalid("KUMONREN_APPROVAL_SECONDS"))
  })
}

pub fn images_are_off_until_their_tokens_are_set_test() -> Nil {
  let name = "KUMONREN_MODEL_IMAGE_TOKENS"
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
  let url = "KUMONREN_TRACES_URL"
  let texts = "KUMONREN_TRACES_TEXTS"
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
  let mode = "KUMONREN_PROMPT_CACHE"
  let cached = "KUMONREN_CACHED_INPUT_PRICE"
  let written = "KUMONREN_CACHE_WRITE_PRICE"
  let assert Ok(_) = with(mode, "")
  let assert Ok(_) = with(cached, "1")
  assert with(mode, "always") == Error(Invalid(mode))
  assert with(cached, "0") == Error(Invalid(cached))
  assert with(written, "cheap") == Error(Invalid(written))
  assert with(mode, "cache_control") == Error(Invalid(cached))
}

pub fn a_local_url_needs_a_decimal_port_in_range_test() -> Nil {
  let name = "KUMONREN_LOCAL_URL"
  use port <- list.each(["1", "00080", "65535"])
  let assert Ok(_) = with(name, "http://localhost:" <> port)
  use address <- list.each([
    "http://localhost:",
    "http://localhost:+4000",
    "http://localhost:-1",
    "http://localhost:0",
    "http://localhost:65536",
    "http://localhost:4_000",
    "http://localhost:４０００",
    "http://localhost:4000/",
    "http://localhost:4000 ",
    "http://127.0.0.1:4000",
    "https://localhost:4000",
  ])
  assert with(name, address) == Error(Invalid(name))
}

/// A part of them would leave the hub without servers in silence.
pub fn the_settings_of_mcp_servers_come_together_test() -> Nil {
  let settings = [
    #("KUMONREN_MCP_CERTIFICATES", "/certificates"),
    #("KUMONREN_MCP_SECRET", string.repeat("m", 32)),
    #("KUMONREN_MCP_GATEWAY_CONFIG", "/gateway/config.json"),
    #("KUMONREN_MCP_HOST", "hub"),
    #("KUMONREN_MCP_GATEWAY_URL", "http://mcp-gateway:3000"),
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
  // The secret alone seals the keys of model providers, and is checked as well.
  let alone = fn(value) { with([#("KUMONREN_MCP_SECRET", value)]) }
  let assert Ok(only) = alone(string.repeat("m", 32))
  assert only.mcp == None
  assert alone("short") == Error(Invalid("KUMONREN_MCP_SECRET"))
  // On one computer the address of the installation itself serves a sign-in.
  let local = [#("KUMONREN_LOCAL_URL", "http://localhost:4100"), ..settings]
  let assert Ok(config.Config(mcp: Some(mcp), ..)) = with(local)
  assert mcp.callback == Some("http://localhost:4100/connections/callback/")
  let given = [#("KUMONREN_PUBLIC_URL", "https://hub.example.com"), ..local]
  let assert Ok(config.Config(mcp: Some(mcp), ..)) = with(given)
  assert mcp.callback == Some("https://hub.example.com/connections/callback/")
  let public = [#("KUMONREN_PUBLIC_URL", "http://localhost:4000"), ..settings]
  let assert Ok(config.Config(mcp: Some(mcp), ..)) = with(public)
  assert mcp.callback == Some("http://localhost:4000/connections/callback/")
  let name = "KUMONREN_MCP_SECRET"
  let secret = fn(value) { with(list.append(settings, [#(name, value)])) }
  assert secret("short") == Error(Invalid(name))
  // The turn key: whoever has one of them must not have the other.
  assert secret(string.repeat("k", 32)) == Error(Invalid(name))
  // While the secret is being changed, the one before it opens keys too.
  let name = "KUMONREN_MCP_SECRET_PREVIOUS"
  let previous = fn(value) { with(list.append(settings, [#(name, value)])) }
  let assert Ok(_) = previous(string.repeat("p", 32))
  assert previous("short") == Error(Invalid(name))
  assert previous(string.repeat("m", 32)) == Error(Invalid(name))
  // Nor may it be the turn key.
  assert previous(string.repeat("k", 32)) == Error(Invalid(name))
  let name = "KUMONREN_MCP_GATEWAY_URL"
  use url <- list.each(["mcp-gateway:3000", "http://mcp-gateway:3000/"])
  assert with(list.append(settings, [#(name, url)])) == Error(Invalid(name))
}
