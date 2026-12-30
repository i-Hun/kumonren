import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/config
import hub/langfuse_settings
import hub/setup/environment
import hub/setup_support
import hub/setup_vault
import hub/support
import hub/traces/settings.{Settings, TextsSent}

pub fn the_vault_cannot_open_either_project_key_under_a_different_setting_name_test() -> Nil {
  let assert Ok(vault) = setup_vault.seals(setup_support.settings())
  let assert Ok(sealed_public) = vault.seal(public, "public-synthetic")
  let assert Ok(sealed_secret) = vault.seal(secret, "secret-synthetic")
  assert sealed_public != "public-synthetic"
  assert sealed_secret != "secret-synthetic"
  assert vault.open(public, sealed_public) == Ok("public-synthetic")
  assert vault.open(secret, sealed_secret) == Ok("secret-synthetic")
  let assert Error(_) = vault.open(secret, sealed_public)
  assert vault.open(public, sealed_secret) |> result.is_error
}

pub fn a_stored_conflict_keeps_the_environment_collector_without_marking_the_revision_applied_test() -> Nil {
  let receiver = "http://collector.internal:4318/v1/traces"
  let get =
    [#(generic, receiver), #(texts, "on"), ..support.settings()]
    |> dict.from_list
    |> support.reader
  let applied = process.new_subject()
  let assert Ok(found) =
    environment.use_stored(get, dict.from_list(complete), fn() {
      process.send(applied, Nil)
    })
  assert found.traces == Some(Settings(receiver, TextsSent))
  assert process.receive(applied, 0) == Error(Nil)
}

const url = "KUMONREN_LANGFUSE_URL"

const public = "KUMONREN_LANGFUSE_PUBLIC_KEY"

const secret = "KUMONREN_LANGFUSE_SECRET_KEY"

const generic = "KUMONREN_TRACES_URL"

const texts = "KUMONREN_TRACES_TEXTS"

const complete = [
  #("KUMONREN_LANGFUSE_URL", "https://langfuse.internal:8443/"),
  #("KUMONREN_LANGFUSE_PUBLIC_KEY", "public-synthetic"),
  #("KUMONREN_LANGFUSE_SECRET_KEY", "secret:synthetic"),
]

fn read(
  extra: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  list.append(support.settings(), extra)
  |> dict.from_list
  |> support.reader
  |> config.read
}

pub fn blank_langfuse_leaves_generic_settings_in_effect_test() -> Nil {
  let empty = [#(url, ""), #(public, ""), #(secret, "")]
  let traces = fn(values) {
    read(values) |> result.map(fn(found) { found.traces })
  }
  assert traces(empty) == Ok(None)
  let receiver = "http://collector.internal:4318/v1/traces"
  assert traces([#(texts, "on"), #(generic, receiver), ..empty])
    == Ok(Some(Settings(receiver, TextsSent)))
}

pub fn a_partial_langfuse_configuration_names_the_unset_setting_test() -> Nil {
  use #(name, _) <- list.each(complete)
  let other_settings = list.filter(complete, fn(pair) { pair.0 != name })
  assert read(other_settings) == Error(config.Missing(name))
  assert read([#(name, ""), ..other_settings]) == Error(config.Missing(name))
}

pub fn a_complete_langfuse_configuration_enables_export_test() -> Nil {
  let assert Ok(found) = read([#(generic, ""), #(texts, "on"), ..complete])
  let assert Some(destination) = config.langfuse_destination(found)
  assert langfuse_settings.credentials(destination)
    == #(
      "https://langfuse.internal:8443",
      "public-synthetic",
      "secret:synthetic",
    )
}

pub fn langfuse_and_a_generic_collector_conflict_without_exposing_values_test() -> Nil {
  let assert Error(config.TraceDestinationConflict) =
    read([#(generic, "https://private.example/v1/traces"), ..complete])
  let message = config.describe(config.TraceDestinationConflict)
  assert string.contains(message, "clear")
  assert string.contains(message, url)
  assert string.contains(message, generic)
  assert !string.contains(message, "private.example")
  assert !string.contains(message, "langfuse.internal")
  assert !string.contains(message, "public-synthetic")
  assert !string.contains(message, "secret:synthetic")
}

pub fn langfuse_accepts_only_origin_urls_and_limits_cleartext_to_literal_loopback_test() -> Nil {
  let credentials = list.drop(complete, 1)
  list.each(
    [
      "http://localhost:3000", "http://127.1:3000", "http://127.0.0.2:3000",
      "http://127.000.000.001:3000", "http://127.0.0.1.example:3000",
      "http://2130706433:3000", "http://[::1]:3000", "https://", "https:///",
      "//langfuse.internal", "https://langfuse.internal//",
      "https://langfuse.internal/app", "https://langfuse.internal/.",
      "https://langfuse.internal/..", "https://langfuse.internal/%2e",
      "https://langfuse.internal?", "https://langfuse.internal/#",
      "https://public:secret@langfuse.internal", "https://@langfuse.internal",
      "https://langfuse.internal\\evil.example", "https://langfuse%2einternal",
      "https://langfuse.internal/\\", "https://2001:db8::1/",
      "https://langfuse.internal/\r", "https://langfuse.internal\t",
      "https://langfuse.internal\u{0085}", " https://langfuse.internal",
      "https://langfuse.internal:", "https://langfuse.internal:/",
      "https://langfuse.internal:0", "https://langfuse.internal:65536",
      "https://langfuse.internal:-443", "https://langfuse.internal:+443",
      "https://langfuse.internal:99999999999999",
    ],
    fn(base) {
      assert read([#(url, base), ..credentials]) == Error(config.Invalid(url))
    },
  )
}

pub fn alternate_ipv4_spellings_are_not_https_origins_test() -> Nil {
  use base <- list.each([
    "https://0x7f000001/", "https://0x7f.1/", "https://0177.0.0.1/",
    "https://127.1/",
  ])
  assert langfuse_settings.validate(base, "public", "secret")
    == Error(company.Invalid(url))
}

pub fn langfuse_canonicalizes_cloud_private_and_local_origins_test() -> Nil {
  let credentials = list.drop(complete, 1)
  use #(base, expected) <- list.each([
    #("https://cloud.langfuse.com", "https://cloud.langfuse.com"),
    #("HTTPS://Private.Langfuse:443/", "https://private.langfuse"),
    #("https://192.168.1.20:65535/", "https://192.168.1.20:65535"),
    #("https://[2001:DB8::8]:8443/", "https://[2001:db8::8]:8443"),
    #("http://127.0.0.1:3000/", "http://127.0.0.1:3000"),
  ])
  let assert Ok(found) = read([#(url, base), ..credentials])
  let assert Some(destination) = config.langfuse_destination(found)
  assert langfuse_settings.credentials(destination).0 == expected
}

pub fn langfuse_validates_each_key_without_including_the_value_in_the_error_test() -> Nil {
  let invalid = [
    " ",
    "key\tvalue",
    "key\r\nvalue",
    "key\u{007F}value",
    "key-é",
    string.repeat("a", 1025),
  ]
  use #(name, values) <- list.each([
    #(public, ["key:value", ..invalid]),
    #(secret, invalid),
  ])
  use invalid <- list.each(values)
  assert read(list.append(complete, [#(name, invalid)]))
    == Error(config.Invalid(name))
}

pub fn explicitly_provided_keys_and_url_cannot_be_empty_test() -> Nil {
  assert langfuse_settings.validate("", "public", "secret")
    == Error(company.Invalid(url))
  assert langfuse_settings.validate("https://langfuse.internal", "", "secret")
    == Error(company.Invalid(public))
  assert langfuse_settings.validate("https://langfuse.internal", "public", "")
    == Error(company.Invalid(secret))
}
