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

pub fn disable_sends_only_an_authenticated_delete_then_waits_for_activation_test() -> Nil {
  let #(url, seen) =
    setup.serve_with_langfuse(True, "{}", 202, "{\"revision\":1}")
  let #(world, said) = setup.world(url, ["", "", "disable", ""], [])
  assert flow.run(world, setup.attended) == exit.Success
  let assert [_, _, disable, activation] = setup.drain(seen)
  assert disable.method == http.Delete
  assert disable.path == "/api/v1/setup/langfuse"
  assert disable.body == ""
  assert disable.authorization == Some("Bearer token")
  assert activation.method == http.Get
  assert activation.path == "/api/v1/setup"
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(text, "Disable Langfuse")
  assert string.contains(text, "Langfuse is disabled.")
  assert !string.contains(text, "synthetic trace")
  assert !string.contains(text, "masked:")
  assert !string.contains(text, "Langfuse origin")
  assert string.contains(text, "Send a first message")
}

pub fn disable_reports_setup_races_without_showing_the_response_test() -> Nil {
  list.each([#(409, "setup_changed"), #(503, "try_again")], fn(reply) {
    let #(url, seen) =
      setup.serve_with_langfuse(
        True,
        "{}",
        reply.0,
        "{\"error\":\"" <> reply.1 <> "\",\"detail\":\"sk-test\"}",
      )
    let #(world, said) = setup.world(url, ["", "", "disable"], [])
    assert flow.run(world, setup.attended) == exit.Refused
    let assert [_, _, disable] = setup.drain(seen)
    assert disable.method == http.Delete
    let text = string.join(setup.drain(said), "\n")
    assert string.contains(text, "could not disable Langfuse")
    assert string.contains(text, "Run `kumonren setup` again")
    assert !string.contains(text, "Langfuse is disabled.")
    assert !string.contains(text, "sk-test")
  })
}

pub fn disable_does_not_claim_success_without_activation_test() -> Nil {
  let #(url, _) = setup.serve_with_langfuse(True, "{}", 202, "{\"revision\":2}")
  let #(world, said) = setup.world(url, ["", "", "disable"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(text, "saved the request to disable Langfuse")
  assert !string.contains(text, "Langfuse is disabled.")
  assert !string.contains(text, "Send a first message")
}

pub fn typing_skip_leaves_langfuse_unchanged_test() -> Nil {
  let #(url, seen) = setup.serve_with_langfuse(True, "{}", 202, accepted)
  let #(world, _) = setup.world(url, ["", "", "skip", ""], [])
  assert flow.run(world, setup.attended) == exit.Success
  assert list.all(setup.drain(seen), fn(asked) { asked.method == http.Get })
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

pub fn an_invalid_acknowledgement_gets_a_fixed_actionable_error_test() -> Nil {
  let #(url, _) =
    setup.serve_with_langfuse(
      True,
      "{}",
      422,
      "{\"error\":\"langfuse_invalid_acknowledgement\",\"detail\":\"pk-test sk-test\"}",
    )
  let #(world, said) =
    setup.world(url, ["", "", "cloud", "pk-test", "sk-test"], [])
  assert flow.run(world, setup.attended) == exit.Refused
  let text = string.join(setup.drain(said), "\n")
  assert string.contains(text, "invalid OTLP acknowledgement")
  assert string.contains(text, "Check the Langfuse origin")
  assert !string.contains(text, "pk-test")
  assert !string.contains(text, "sk-test")
  assert !string.contains(text, "accepted the synthetic trace")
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
