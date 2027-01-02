//// The settings of a personal installation, with a fake store and model.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/http.{type Method, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support
import hub/context
import hub/key_support
import hub/openapi
import hub/router
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup/updates
import hub/setup_support
import hub/support
import installation
import model_probe
import people
import pog
import wisp
import wisp/simulate

const url = "https://models.example.com/v1"

const prices = [
  #("input_price", Some(3_000_000)),
  #("output_price", Some(4_000_000)),
]

fn wanted(url: String, key: Option(String)) -> draft.Model {
  draft.Model(url:, model: "m-new", key:, profile: None, numbers: prices)
}

fn model_request(
  method: Method,
  path: String,
  fields: List(#(String, json.Json)),
) -> wisp.Request {
  simulate.request(method, "/api/v1/setup/" <> path)
  |> simulate.json_body(
    json.object([
      #("url", json.string(url)),
      #("model", json.string("m-new")),
      #("key", json.string("sk-new")),
      #("input_price", json.int(3_000_000)),
      #("output_price", json.int(4_000_000)),
      ..fields
    ]),
  )
}

fn as_local(request: wisp.Request, hub: context.Context) -> wisp.Response {
  request
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> router.handle(hub)
}

fn hub() -> context.Context {
  let database = pog.named_connection(process.new_name("no_setup_database"))
  context.Context(
    ..context.build(database, support.configuration(), None),
    record: fn(_) { Ok(Nil) },
    refused_before: fn(_, _, _) { Ok(False) },
    kept_providers: fn() { Ok([]) },
  )
}

/// Stored values go to the subject, and so does each restart.
fn setup(
  probe: Result(Nil, model_probe.Failure),
  saved: process.Subject(List(#(String, String))),
  restarts: process.Subject(Nil),
) -> flow.Setup {
  flow.Setup(
    environment: setup_support.settings(),
    load: fn() { Ok(flow.Stored(dict.new(), [], 0, 0)) },
    store_checked: fn(_, _, values) {
      process.send(saved, values)
      Ok(1)
    },
    probe: fn(_) { probe },
    probe_langfuse: fn(_) { panic as "not a Langfuse check" },
    restart: fn() { process.send(restarts, Nil) },
  )
}

pub fn a_model_that_answers_is_stored_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup(Ok(Nil), saved, process.new_subject())
  assert flow.save_model(setup, wanted(url, Some("sk-new"))) == Ok(1)
  let assert Ok(values) = process.receive(saved, 0)
  assert list.key_find(values, "KUMONREN_MODEL_KEY") == Ok("sk-new")
  assert list.key_find(values, "KUMONREN_CONTEXT_TOKENS") != Error(Nil)
}

pub fn a_failed_check_stores_nothing_test() -> Nil {
  let saved = process.new_subject()
  let setup =
    setup(Error(model_probe.Unauthorized), saved, process.new_subject())
  assert flow.save_model(setup, wanted(url, Some("sk-new")))
    == Error(flow.CheckFailed(model_probe.Unauthorized))
  assert process.receive(saved, 0) == Error(Nil)
}

pub fn the_price_of_another_model_is_never_guessed_test() -> Nil {
  let setup = setup(Ok(Nil), process.new_subject(), process.new_subject())
  let unpriced = draft.Model(..wanted(url, Some("sk")), numbers: [])
  assert flow.check(setup, unpriced)
    == Error(flow.Invalid("KUMONREN_INPUT_PRICE"))
}

pub fn the_connected_model_without_a_price_gets_no_guessed_one_test() -> Nil {
  let settings = setup_support.settings()
  let unpriced = fn(without) {
    flow.Setup(
      ..setup(Ok(Nil), process.new_subject(), process.new_subject()),
      environment: fn(name) {
        case name == without {
          True -> None
          False -> settings(name)
        }
      },
    )
  }
  let connected =
    draft.Model(
      url: "http://provider.invalid/v1",
      model: support.model,
      key: None,
      profile: None,
      numbers: [],
    )
  use name <- list.each(["KUMONREN_INPUT_PRICE", "KUMONREN_OUTPUT_PRICE"])
  assert flow.check(unpriced(name), connected) == Error(flow.Invalid(name))
}

pub fn a_key_never_goes_to_a_new_address_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup(Ok(Nil), saved, process.new_subject())
  assert flow.save_model(setup, wanted(url, None))
    == Error(flow.Invalid("KUMONREN_MODEL_KEY"))
  assert process.receive(saved, 0) == Error(Nil)
}

pub fn the_validators_of_the_hub_refuse_a_wrong_value_test() -> Nil {
  let setup = setup(Ok(Nil), process.new_subject(), process.new_subject())
  let small =
    draft.Model(..wanted(url, Some("sk")), numbers: [
      #("context_tokens", Some(100)),
      ..prices
    ])
  assert flow.check(setup, small)
    == Error(flow.Invalid("KUMONREN_CONTEXT_TOKENS"))
}

pub fn money_outside_the_ledger_range_is_unprocessable_in_setup_test() -> Nil {
  let saved = process.new_subject()
  let restarts = process.new_subject()
  let setup = setup(Ok(Nil), saved, restarts)
  let hub = setup_support.with_setup(hub(), setup)
  use #(field, name) <- list.each([
    #("budget_micro", "KUMONREN_BUDGET_MICRO"),
    #("turn_limit_micro", "KUMONREN_TURN_LIMIT_MICRO"),
  ])
  let too_large = 9_007_199_254_740_992
  let fields = [#(field, json.int(too_large))]
  let check = model_request(Post, "check", fields) |> as_local(hub)
  let save = model_request(Put, "model", fields) |> as_local(hub)
  let expected = "{\"error\":\"invalid\",\"field\":\"" <> name <> "\"}"
  assert check.status == 422
  assert simulate.read_body(check) == expected
  assert save.status == 422
  assert simulate.read_body(save) == expected
  assert process.receive(saved, 0) == Error(Nil)
  assert process.receive(restarts, 0) == Error(Nil)
}

/// An empty stored value stands over the one of the environment.
pub fn a_turn_limit_is_kept_taken_away_and_absent_in_setup_test() -> Nil {
  let limit = "KUMONREN_TURN_LIMIT_MICRO"
  let saved = process.new_subject()
  let setup = setup(Ok(Nil), saved, process.new_subject())
  let put = fn(setup, fields) {
    let response =
      model_request(Put, "model", fields)
      |> as_local(setup_support.with_setup(hub(), setup))
    assert response.status == 202
    let assert Ok(values) = process.receive(saved, 0)
    list.key_find(values, limit)
  }
  let shown = fn(setup) {
    simulate.request(Get, "/api/v1/setup")
    |> as_local(setup_support.with_setup(hub(), setup))
    |> simulate.read_body
  }
  // One that an installation has stays until somebody changes it.
  assert string.contains(shown(setup), "\"turn_limit_micro\":1000000")
  assert put(setup, []) == Ok("1000000")
  assert put(setup, [#("turn_limit_micro", json.null())]) == Ok("")
  let new =
    flow.Setup(
      ..setup,
      environment: environment.over(
        dict.from_list([#(limit, "")]),
        setup.environment,
      ),
    )
  assert string.contains(shown(new), "\"turn_limit_micro\":null")
  assert put(new, []) == Ok("")
  assert put(new, [#("turn_limit_micro", json.int(500_000))]) == Ok("500000")
}

pub fn a_setup_save_records_the_change_before_it_schedules_the_restart_test() -> Nil {
  let events = process.new_subject()
  let setup = setup(Ok(Nil), process.new_subject(), process.new_subject())
  let setup =
    flow.Setup(..setup, restart: fn() { process.send(events, "restart") })
  let hub =
    context.Context(..hub(), record: fn(entry: audit.Action) {
      process.send(events, entry.name)
      Ok(Nil)
    })
  let response =
    model_request(Put, "model", [])
    |> as_local(setup_support.with_setup(hub, setup))
  assert response.status == 202
  assert process.receive(events, 0) == Ok("setup.model")
  assert process.receive(events, 0) == Ok("restart")
}

pub fn an_unusable_stored_revision_is_not_applied_at_startup_test() -> Nil {
  let get = support.reader(dict.from_list(support.settings()))
  let acknowledged = process.new_subject()
  use name <- list.each([
    "KUMONREN_BUDGET_MICRO", "KUMONREN_TURN_LIMIT_MICRO",
    "KUMONREN_TURN_REQUEST_LIMIT",
  ])
  let stored =
    dict.from_list([
      #("KUMONREN_MODEL", "m-new"),
      #(name, "9007199254740992"),
    ])
  let assert Ok(found) =
    environment.use_stored(get, stored, fn() { process.send(acknowledged, Nil) })
  assert found.model == support.model
  assert process.receive(acknowledged, 0) == Error(Nil)
}

pub fn a_chat_is_set_beside_the_others_and_turned_off_alone_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup(Ok(Nil), saved, process.new_subject())
  assert flow.save_chat(setup, draft.Telegram(Some("1:abc"))) == Ok(1)
  let assert Ok(values) = process.receive(saved, 0)
  assert list.key_find(values, "KUMONREN_TELEGRAM_TOKEN") == Ok("1:abc")
  assert list.key_find(values, "KUMONREN_SLACK_BOT_TOKEN") == Error(Nil)
  assert flow.save_chat(setup, draft.Off(installation.slack_names)) == Ok(1)
  assert process.receive(saved, 0)
    == Ok([#("KUMONREN_SLACK_APP_TOKEN", ""), #("KUMONREN_SLACK_BOT_TOKEN", "")])
  assert flow.save_chat(setup, draft.AllOff) == Ok(1)
  let assert Ok(values) = process.receive(saved, 0)
  assert list.key_find(values, "KUMONREN_MATTERMOST_URL") == Ok("")
  assert list.key_find(values, "KUMONREN_TELEGRAM_TOKEN") == Ok("")
  assert flow.save_chat(setup, draft.Telegram(None))
    == Error(flow.Invalid("KUMONREN_TELEGRAM_TOKEN"))
}

/// A client of the version with one chat meant to replace it, and still does.
pub fn a_write_without_keep_others_replaces_the_chat_that_was_set_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup(Ok(Nil), saved, process.new_subject())
  let base = setup_support.settings()
  let environment = fn(name) {
    case name {
      "KUMONREN_SLACK_APP_TOKEN" -> Some("xapp-set")
      "KUMONREN_SLACK_BOT_TOKEN" -> Some("xoxb-set")
      _ -> base(name)
    }
  }
  let hub = setup_support.with_setup(hub(), flow.Setup(..setup, environment:))
  let put = fn(fields) {
    let response =
      model_request(Put, "chat", [
        #("kind", json.string("telegram")),
        #("token", json.string("1:abc")),
        ..fields
      ])
      |> as_local(hub)
    assert response.status == 202
    let assert Ok(values) = process.receive(saved, 0)
    values
  }
  let replaced = put([])
  assert list.key_find(replaced, "KUMONREN_TELEGRAM_TOKEN") == Ok("1:abc")
  assert list.key_find(replaced, "KUMONREN_SLACK_BOT_TOKEN") == Ok("")
  assert list.key_find(replaced, "KUMONREN_SLACK_APP_TOKEN") == Ok("")
  let added = put([#("keep_others", json.bool(True))])
  assert list.key_find(added, "KUMONREN_TELEGRAM_TOKEN") == Ok("1:abc")
  assert list.key_find(added, "KUMONREN_SLACK_BOT_TOKEN") == Error(Nil)
}

pub fn a_credential_that_is_not_typed_keeps_its_source_test() -> Nil {
  let saved = process.new_subject()
  let environment_with = fn(token) {
    environment.over(
      dict.from_list([#("KUMONREN_TELEGRAM_TOKEN", token)]),
      setup_support.settings(),
    )
  }
  let setup =
    flow.Setup(
      ..setup(Ok(Nil), saved, process.new_subject()),
      environment: environment_with("1:first"),
    )
  assert flow.save_chat(setup, draft.Alone(draft.Telegram(None))) == Ok(1)
  let assert Ok(values) = process.receive(saved, 0)
  assert list.key_find(values, "KUMONREN_TELEGRAM_TOKEN") == Error(Nil)
  assert list.key_find(values, "KUMONREN_SLACK_BOT_TOKEN") == Ok("")
  let effective =
    environment.effective(dict.from_list(values), environment_with("1:rotated"))
  assert effective("KUMONREN_TELEGRAM_TOKEN") == Some("1:rotated")
}

pub fn a_chat_is_not_saved_over_another_save_test() -> Nil {
  let saved = process.new_subject()
  let setup =
    flow.Setup(
      ..setup(Ok(Nil), saved, process.new_subject()),
      load: fn() { Ok(flow.Stored(dict.new(), [], 7, 7)) },
      store_checked: fn(revision, _, _) {
        assert revision == 7
        Error(flow.StoreChanged)
      },
    )
  assert flow.save_chat(setup, draft.Telegram(Some("1:abc")))
    == Error(flow.Changed)
  assert process.receive(saved, 0) == Error(Nil)
}

/// A token that is not typed goes only where its own source says.
pub fn an_inherited_mattermost_pair_keeps_its_source_test() -> Nil {
  let saved = process.new_subject()
  let environment_with = fn(url, token) {
    environment.over(
      dict.from_list([
        #("KUMONREN_MATTERMOST_URL", url),
        #("KUMONREN_MATTERMOST_TOKEN", token),
      ]),
      setup_support.settings(),
    )
  }
  let setup =
    flow.Setup(
      ..setup(Ok(Nil), saved, process.new_subject()),
      environment: environment_with("https://one.example", "first"),
      load: fn() {
        let values = [#("KUMONREN_MATTERMOST_URL", "https://one.example")]
        Ok(flow.Stored(dict.from_list(values), [], 1, 1))
      },
      store_checked: fn(_, replaced, values) {
        assert replaced
          == ["KUMONREN_MATTERMOST_URL", "KUMONREN_MATTERMOST_TOKEN"]
        process.send(saved, values)
        Ok(2)
      },
    )
  assert flow.save_chat(setup, draft.Mattermost("https://one.example", None))
    == Ok(2)
  let assert Ok(values) = process.receive(saved, 0)
  assert list.key_find(values, "KUMONREN_MATTERMOST_URL") == Error(Nil)
  let effective =
    environment.effective(
      dict.from_list(values),
      environment_with("https://two.example", "second"),
    )
  assert effective("KUMONREN_MATTERMOST_URL") == Some("https://two.example")
  assert effective("KUMONREN_MATTERMOST_TOKEN") == Some("second")
}

pub fn what_is_read_holds_no_secret_test() -> Nil {
  let setup = setup(Ok(Nil), process.new_subject(), process.new_subject())
  let response =
    simulate.request(Get, "/api/v1/setup")
    |> as_local(setup_support.with_setup(hub(), setup))
  assert response.status == 200
  let body = simulate.read_body(response)
  let assert Ok(key) =
    dict.get(dict.from_list(support.settings()), "KUMONREN_MODEL_KEY")
  assert !string.contains(body, key)
  assert string.contains(body, "\"key_set\":true")
  // A client of the version with one chat reads that field.
  assert string.contains(body, "\"chat\":{\"kind\":\"none\"")
}

fn installation_hub(
  database: pog.Connection,
  settings: List(#(String, Option(String))),
) -> context.Context {
  let setup = setup(Ok(Nil), process.new_subject(), process.new_subject())
  let environment = fn(name) {
    case list.key_find(settings, name) {
      Ok(value) -> value
      Error(Nil) -> setup.environment(name)
    }
  }
  context.build(database, support.configuration(), None)
  |> setup_support.with_setup(flow.Setup(..setup, environment:))
}

fn assert_availability(
  ask: fn(String) -> #(Int, String),
  setup: Bool,
  version: Bool,
) -> Nil {
  let #(status, body) = ask("/api/v1/me")
  assert status == 200
  let me = openapi.parse(body)
  assert openapi.get(me, ["setup_available"]) == Some(openapi.Flag(setup))
  assert openapi.get(me, ["team_setup_available"]) == Some(openapi.Flag(False))
  assert openapi.get(me, ["version_available"]) == Some(openapi.Flag(version))
  use #(path, available) <- list.each([
    #("/api/v1/setup", setup),
    #("/api/v1/setup/status", False),
    #("/api/v1/version", version),
  ])
  let answer = ask(path)
  case available {
    True -> {
      assert answer.0 == 200
    }
    False -> {
      assert answer == #(404, "{\"error\":\"not_available\"}")
    }
  }
}

pub fn me_reports_which_installation_reads_the_local_user_can_make_test() -> Nil {
  use database <- support.with_database
  let version = #("KUMONREN_VERSION", Some("1.0.0"))
  let enabled = installation_hub(database, [version])
  let browser = api_session_support.sign_in(enabled)
  let ask = fn(hub, path) {
    support.send(hub, api_session_support.ask(browser, Get, path))
  }
  assert_availability(ask(enabled, _), True, True)
  assert_availability(
    fn(path) {
      simulate.request(Get, path)
      |> simulate.header("authorization", "Bearer " <> support.access_token)
      |> support.send(enabled, _)
    },
    True,
    True,
  )
  use #(settings, setup, version_available) <- list.each([
    #([#("KUMONREN_MODEL_SETUP", None), version], False, True),
    #([#("KUMONREN_MCP_SECRET", Some("too short")), version], False, True),
    #(
      [#("KUMONREN_OIDC_ISSUER", Some("https://company.example")), version],
      False,
      True,
    ),
    #([], True, False),
    #([#("KUMONREN_VERSION", Some(""))], True, False),
  ])
  assert_availability(
    ask(installation_hub(database, settings), _),
    setup,
    version_available,
  )
}

pub fn installation_reads_stay_unavailable_to_company_users_and_programs_test() -> Nil {
  use database <- support.with_database
  let enabled =
    installation_hub(database, [#("KUMONREN_VERSION", Some("1.0.0"))])
  let #(company, browser, _) = api_session_support.company(enabled, "Ada")
  assert_availability(
    fn(path) {
      support.send(company, api_session_support.ask(browser, Get, path))
    },
    False,
    False,
  )
  let key = key_support.key(enabled, people.local_user.id)
  use path <- list.each(["me", "setup", "setup/status", "version"])
  assert key_support.read(enabled, key, path)
    == key_support.problem("not_for_keys", 401)
  assert support.send(enabled, simulate.request(Get, "/api/v1/" <> path))
    == key_support.problem("unauthorized", 401)
}

pub fn the_latest_version_is_read_after_redirects_test() -> Nil {
  let get = fn(address) {
    case address {
      "https://x.test/latest" ->
        Ok(updates.Answer(302, [#("location", "/v/1.2.0")], <<>>))
      "https://x.test/v/1.2.0" -> Ok(updates.Answer(200, [], <<"v1.2.0\n">>))
      _ -> Error(updates.Unread)
    }
  }
  assert updates.latest(get, "https://x.test/latest") == Ok("1.2.0")
  let page = fn(_) { Ok(updates.Answer(200, [], <<"<html>":utf8>>)) }
  assert updates.latest(page, "https://x.test/latest") == Error(updates.Unread)
}
