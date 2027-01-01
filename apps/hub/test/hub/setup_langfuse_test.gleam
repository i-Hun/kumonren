//// Personal setup checks a synthetic trace before changing the installation.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/http.{Delete, Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/collector
import hub/context.{Context}
import hub/langfuse
import hub/langfuse_settings
import hub/router
import hub/setup/flow
import hub/setup_support
import hub/support
import hub/traces/langfuse_receiver as receiver
import pog
import wisp
import wisp/simulate

const base = "https://traces.example.test"

const public_key = "pk-test-public"

const secret_key = "sk-test-secret"

const trace_id = "123456789abcdef0123456789abcdef0"

const disable_request = "/api/v1/setup/langfuse"

fn request(url: String, public: String, secret: String) -> wisp.Request {
  simulate.request(Put, "/api/v1/setup/langfuse")
  |> simulate.json_body(
    json.object([
      #("url", json.string(url)),
      #("public_key", json.string(public)),
      #("secret_key", json.string(secret)),
    ]),
  )
}

fn as_local(request: wisp.Request, hub: context.Context) -> wisp.Response {
  request
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> router.handle(hub)
}

fn hub(setup: flow.Setup) -> context.Context {
  let database = pog.named_connection(process.new_name("no_setup_database"))
  Context(
    ..context.build(database, support.configuration(), None),
    record: fn(_) { Ok(Nil) },
  )
  |> setup_support.with_setup(setup)
}

fn fixture(events: process.Subject(String)) -> flow.Setup {
  flow.Setup(
    environment: setup_support.settings(),
    load: fn() { Ok(flow.Stored(dict.new(), [], 5, 5)) },
    store: fn(_) { panic as "not an unconditional save" },
    store_checked: fn(_, _, _) {
      process.send(events, "store")
      Ok(6)
    },
    probe: fn(_) { panic as "not a model check" },
    probe_langfuse: fn(_) {
      process.send(events, "probe")
      Ok(trace_id)
    },
    restart: fn() { process.send(events, "restart") },
  )
}

pub fn langfuse_write_needs_the_local_installation_guard_test() -> Nil {
  let events = process.new_subject()
  let setup = fixture(events)
  let disabled =
    flow.Setup(..setup, environment: fn(name) {
      case name {
        "KUMONREN_MODEL_SETUP" -> None
        _ -> setup.environment(name)
      }
    })
  let unsigned = request(base, public_key, secret_key)
  let anonymous = router.handle(unsigned, hub(setup))
  assert anonymous.status == 401
  let forbidden = as_local(unsigned, hub(disabled))
  assert forbidden.status == 404
  assert simulate.read_body(forbidden) == "{\"error\":\"not_available\"}"
  assert process.receive(events, 0) == Error(Nil)
}

pub fn invalid_langfuse_write_is_redacted_and_has_no_side_effects_test() -> Nil {
  let events = process.new_subject()
  let response =
    as_local(
      request(base, public_key <> ":bad", secret_key),
      hub(fixture(events)),
    )
  assert response.status == 422
  assert simulate.read_body(response)
    == "{\"error\":\"invalid\",\"field\":\"KUMONREN_LANGFUSE_PUBLIC_KEY\"}"
  assert process.receive(events, 0) == Error(Nil)
}

pub fn existing_generic_destination_is_not_replaced_test() -> Nil {
  let events = process.new_subject()
  let setup = fixture(events)
  let configured =
    flow.Setup(..setup, environment: fn(name) {
      case name {
        "KUMONREN_TRACES_URL" ->
          Some("https://collector.example.test/v1/traces")
        _ -> setup.environment(name)
      }
    })
  use setup <- list.each([
    configured,
    with_installed_keys(configured),
    flow.Setup(..configured, load: fn() {
      Ok(flow.Stored(blank_trace_settings(), [], 7, 7))
    }),
  ])
  let response = as_local(request(base, public_key, secret_key), hub(setup))
  assert response.status == 422
  assert simulate.read_body(response) == "{\"error\":\"destination_conflict\"}"
  assert process.receive(events, 0) == Error(Nil)
}

pub fn accepted_check_saves_the_checked_values_then_audits_and_restarts_test() -> Nil {
  let events = process.new_subject()
  let setup =
    flow.Setup(
      ..fixture(events),
      probe_langfuse: fn(destination) {
        assert langfuse_settings.credentials(destination)
          == #(base, public_key, secret_key)
        process.send(events, "probe")
        Ok(trace_id)
      },
      store_checked: fn(revision, _, values) {
        assert revision == 5
        assert dict.from_list(values)
          == dict.from_list([
            #("KUMONREN_LANGFUSE_URL", base),
            #("KUMONREN_LANGFUSE_PUBLIC_KEY", public_key),
            #("KUMONREN_LANGFUSE_SECRET_KEY", secret_key),
          ])
        process.send(events, "store")
        Ok(6)
      },
    )
  let context =
    Context(..hub(setup), record: fn(action: audit.Action) {
      assert action.name == "setup.langfuse"
      assert action.target == "installation"
      assert action.outcome == audit.Done
      assert action.facts == dict.new()
      process.send(events, "audit")
      Ok(Nil)
    })
  let response = as_local(request(base <> "/", public_key, secret_key), context)
  assert response.status == 202
  assert simulate.read_body(response)
    == "{\"revision\":6,\"trace_id\":\"" <> trace_id <> "\"}"
  use event <- list.each(["probe", "store", "audit", "restart"])
  assert process.receive(events, 0) == Ok(event)
}

pub fn failed_check_never_writes_or_restarts_test() -> Nil {
  use #(failure, error) <- list.each([
    #(collector.Refused(401), "{\"error\":\"langfuse_refused\",\"status\":401}"),
    #(collector.Refused(404), "{\"error\":\"langfuse_refused\",\"status\":404}"),
    #(collector.Refused(302), "{\"error\":\"langfuse_refused\",\"status\":302}"),
    #(collector.NoAnswer, "{\"error\":\"langfuse_unreachable\"}"),
    #(collector.PartialRejection, "{\"error\":\"langfuse_partial_rejection\"}"),
  ])
  let events = process.new_subject()
  let setup =
    flow.Setup(..fixture(events), probe_langfuse: fn(_) {
      process.send(events, "probe")
      Error(failure)
    })
  let response = as_local(request(base, public_key, secret_key), hub(setup))
  assert response.status == 422
  assert simulate.read_body(response) == error
  assert process.receive(events, 0) == Ok("probe")
  assert process.receive(events, 0) == Error(Nil)
}

pub fn stale_checked_write_does_not_audit_or_restart_test() -> Nil {
  let events = process.new_subject()
  let setup =
    flow.Setup(..fixture(events), store_checked: fn(revision, _, _) {
      assert revision == 5
      Error(flow.StoreChanged)
    })
  let context =
    Context(..hub(setup), record: fn(_) {
      process.send(events, "audit")
      Ok(Nil)
    })
  let response = as_local(request(base, public_key, secret_key), context)
  assert response.status == 409
  assert simulate.read_body(response) == "{\"error\":\"setup_changed\"}"
  assert process.receive(events, 0) == Ok("probe")
  assert process.receive(events, 0) == Error(Nil)
}

pub fn an_invalid_acknowledgement_cannot_save_or_restart_setup_test() -> Nil {
  use reply <- list.each([
    receiver.json_reply(receiver.webhook_job),
    receiver.json_reply(
      "{\"ok\":true,\"detail\":\"remote credential or diagnostic\"}",
    ),
    receiver.Reply(202, [], ""),
  ])
  use url, received <- receiver.with_receiver(fn(_) { reply })
  let events = process.new_subject()
  let setup = flow.Setup(..fixture(events), probe_langfuse: langfuse.check)
  let context =
    Context(..hub(setup), record: fn(_) {
      process.send(events, "audit")
      Ok(Nil)
    })
  let response = as_local(request(url, public_key, secret_key), context)
  let assert Ok(_) = process.receive(received, 0)
  assert #(
      response.status,
      simulate.read_body(response),
      list.filter_map([Nil, Nil, Nil], fn(_) { process.receive(events, 0) }),
    )
    == #(422, "{\"error\":\"langfuse_invalid_acknowledgement\"}", [])
}

pub fn disable_saves_exactly_three_blank_overrides_without_a_probe_test() -> Nil {
  let events = process.new_subject()
  let setup = with_installed_keys(fixture(events))
  let setup =
    flow.Setup(..setup, store_checked: fn(revision, _, values) {
      assert revision == 6
      assert dict.from_list(values) == blank_trace_settings()
      assert list.length(values) == 3
      process.send(events, "store")
      Ok(7)
    })
  let context =
    Context(..hub(setup), record: fn(action: audit.Action) {
      assert action.name == "setup.langfuse.disable"
      assert action.facts == dict.new()
      process.send(events, "audit")
      Ok(Nil)
    })
  let response = as_local(simulate.request(Delete, disable_request), context)
  assert response.status == 202
  assert simulate.read_body(response) == "{\"revision\":7}"
  use event <- list.each(["store", "audit", "restart"])
  assert process.receive(events, 0) == Ok(event)
}

pub fn disable_keeps_existing_guard_and_does_not_restart_on_a_stale_write_test() -> Nil {
  let events = process.new_subject()
  let setup = fixture(events)
  let request = simulate.request(Delete, disable_request)
  assert router.handle(request, hub(setup)).status == 401
  let locked =
    flow.Setup(..setup, environment: fn(name) {
      case name {
        "KUMONREN_MODEL_SETUP" -> None
        _ -> setup.environment(name)
      }
    })
  assert as_local(request, hub(locked)).status == 404
  assert process.receive(events, 0) == Error(Nil)
  let stale =
    flow.Setup(..setup, store_checked: fn(revision, _, _) {
      assert revision == 5
      Error(flow.StoreChanged)
    })
  let context =
    Context(..hub(stale), record: fn(_) {
      process.send(events, "audit")
      Ok(Nil)
    })
  let response = as_local(request, context)
  assert response.status == 409
  assert simulate.read_body(response) == "{\"error\":\"setup_changed\"}"
  assert process.receive(events, 0) == Error(Nil)
}

fn blank_trace_settings() -> dict.Dict(String, String) {
  dict.from_list([
    #("KUMONREN_LANGFUSE_URL", ""),
    #("KUMONREN_LANGFUSE_PUBLIC_KEY", ""),
    #("KUMONREN_LANGFUSE_SECRET_KEY", ""),
  ])
}

pub fn a_new_origin_cannot_reuse_the_installed_project_keys_test() -> Nil {
  let events = process.new_subject()
  let setup = with_installed_keys(fixture(events))
  let candidate =
    simulate.request(Put, "/api/v1/setup/langfuse")
    |> simulate.json_body(
      json.object([
        #("url", json.string("https://another.example.test")),
        #("public_key", json.string("pk-new")),
      ]),
    )
    |> as_local(hub(setup))
  assert candidate.status == 422
  assert simulate.read_body(candidate) == "{\"error\":\"invalid_body\"}"
  assert process.receive(events, 0) == Error(Nil)
}

pub fn setup_read_does_not_show_langfuse_credentials_or_destination_test() -> Nil {
  let setup = with_installed_keys(fixture(process.new_subject()))
  let response = as_local(simulate.request(Get, "/api/v1/setup"), hub(setup))
  assert response.status == 200
  let body = simulate.read_body(response)
  assert !string.contains(body, base)
  assert !string.contains(body, public_key)
  assert !string.contains(body, secret_key)
}

fn with_installed_keys(setup: flow.Setup) -> flow.Setup {
  flow.Setup(..setup, load: fn() {
    Ok(flow.Stored(
      dict.from_list([
        #("KUMONREN_LANGFUSE_URL", base),
        #("KUMONREN_LANGFUSE_PUBLIC_KEY", public_key),
        #("KUMONREN_LANGFUSE_SECRET_KEY", secret_key),
      ]),
      [],
      6,
      6,
    ))
  })
}
