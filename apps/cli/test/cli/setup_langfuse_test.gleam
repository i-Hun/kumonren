import cli/command
import cli/exit
import cli/setup/flow
import cli/setup_test as setup
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string

const accepted =
  "{\"revision\":1,\"trace_id\":\"11111111111111111111111111111111\"}"

pub fn enter_keeps_what_is_connected_test() -> Nil {
  let #(url, seen) = setup.serve_with_langfuse(True, "{}", 202, accepted)
  let #(world, said) = setup.world(url, ["", "", "", ""], [])
  assert flow.run(world, setup.attended) == exit.Success
  assert list.all(setup.drain(seen), fn(asked) { asked.method == http.Get })
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(text, "old-model")
  assert string.contains(text, "Langfuse (Enter skips)")
  assert string.contains(text, "Send a first message")
}

pub fn cloud_checks_once_with_two_fresh_masked_keys_test() -> Nil {
  let #(url, seen) = setup.serve_with_langfuse(True, "{}", 202, accepted)
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test", ""], [
      #("KUMONREN_LANGFUSE_PUBLIC_KEY", "pk-unused"),
      #("KUMONREN_LANGFUSE_SECRET_KEY", "sk-unused"),
    ])
  assert flow.run(world, setup.attended) == exit.Success
  let assert [save] = setup.saves(seen)
  assert save.path == "/api/v1/setup/langfuse"
  assert json.parse(save.body, decode.at(["url"], decode.string))
    == Ok("https://cloud.langfuse.com")
  assert json.parse(save.body, decode.at(["public_key"], decode.string))
    == Ok("pk-test")
  assert json.parse(save.body, decode.at(["secret_key"], decode.string))
    == Ok("sk-test")
  let output = setup.drain(said)
  assert list.filter(output, string.starts_with(_, "masked: "))
    == [
      "masked: Langfuse public key (hidden): ",
      "masked: Langfuse secret key (hidden): ",
    ]
  let text = string.join(output, "\n")
  assert !string.contains(text, "pk-test")
  assert !string.contains(text, "sk-test")
  assert !string.contains(text, "Langfuse origin")
  assert string.contains(text, "accepted the synthetic trace")
  assert string.contains(text, "11111111111111111111111111111111")
  assert string.contains(text, "does not confirm indexing")
}

pub fn custom_origin_is_forwarded_to_the_authorized_hub_test() -> Nil {
  let origin = "https://us.cloud.langfuse.com"
  let #(url, seen) = setup.serve_with_langfuse(True, "{}", 202, accepted)
  let #(world, _) =
    setup.world(url, ["", "", "custom", origin, "pk-test", "sk-test", ""], [])
  assert flow.run(world, setup.attended) == exit.Success
  let assert [save] = setup.saves(seen)
  assert save.path == "/api/v1/setup/langfuse"
  assert save.authorization == Some("Bearer token")
  assert json.parse(save.body, decode.at(["url"], decode.string)) == Ok(origin)
}

pub fn a_langfuse_refusal_stops_setup_without_echoing_credentials_test() -> Nil {
  let #(url, seen) =
    setup.serve_with_langfuse(
      True,
      "{}",
      422,
      "{\"error\":\"langfuse_refused\",\"status\":401,\"detail\":\"pk-test sk-test\"}",
    )
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test", "message"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  let requests = setup.drain(seen)
  assert list.length(
      list.filter(requests, fn(asked) { asked.method != http.Get }),
    )
    == 1
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(text, "Check the project keys")
  assert !string.contains(text, "pk-test")
  assert !string.contains(text, "sk-test")
  assert !string.contains(text, "accepted the synthetic trace")
  assert !string.contains(text, "Send a first message")
}

pub fn an_unreadable_request_gets_a_fixed_actionable_error_test() -> Nil {
  let #(url, _) =
    setup.serve_with_langfuse(
      True,
      "{}",
      422,
      "{\"error\":\"invalid_body\",\"detail\":\"pk-test sk-test\"}",
    )
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(
    text,
    "Check that the hub and CLI are the same version",
  )
  assert !string.contains(text, "pk-test")
  assert !string.contains(text, "sk-test")
}

pub fn a_bad_trace_id_is_not_displayed_as_a_success_test() -> Nil {
  let #(url, _) =
    setup.serve_with_langfuse(
      True,
      "{}",
      202,
      "{\"revision\":1,\"trace_id\":\"sk-test\"}",
    )
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  let text = string.join(setup.drain(said), "\n")
  assert !string.contains(text, "sk-test")
  assert !string.contains(text, "accepted the synthetic trace")
}

pub fn unknown_error_codes_are_not_displayed_test() -> Nil {
  let #(url, _) =
    setup.serve_with_langfuse(True, "{}", 422, "{\"error\":\"sk-test\"}")
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  assert !string.contains(string.join(setup.drain(said), "\n"), "sk-test")
}

pub fn the_noninteractive_wizard_never_offers_or_enables_langfuse_test() -> Nil {
  let #(url, seen) = setup.serve_with_langfuse(True, "{}", 202, accepted)
  let #(world, said) =
    setup.world(url, ["cloud", "pk-test", "sk-test"], [
      #("KUMONREN_LANGFUSE_URL", "https://cloud.langfuse.com"),
      #("KUMONREN_LANGFUSE_PUBLIC_KEY", "pk-test"),
      #("KUMONREN_LANGFUSE_SECRET_KEY", "sk-test"),
    ])
  let wizard = command.Wizard(..setup.attended, interactive: False)
  assert flow.run(world, wizard) == exit.Success
  assert setup.saves(seen) == []
  assert !string.contains(string.join(setup.drain(said), "\n"), "Langfuse")
}
