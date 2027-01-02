//// Setup and version answers from the router.

import envoy
import exception
import gleam/dict
import gleam/http.{Delete, Get, Post, Put}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support
import hub/collector
import hub/context.{type Context, Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/setup/flow.{Setup}
import hub/setup_support
import hub/support
import installation
import model_probe
import rights
import wisp.{type Request}
import wisp/simulate

const model =
  "{\"url\":\"https://models.example.com/v1\",\"model\":\"m-new\",\"key\":\"sk-new\",\"input_price\":1000000,\"output_price\":1000000}"

const invalid_model = "{\"url\":\"\",\"model\":\"m-new\"}"

const langfuse =
  "{\"url\":\"https://trace.example.com\",\"public_key\":\"pk-test\",\"secret_key\":\"sk-test\"}"

const invalid_langfuse =
  "{\"url\":\"https://trace.example.com/path\",\"public_key\":\"pk-test\",\"secret_key\":\"sk-test\"}"

fn setup_fixture() -> flow.Setup {
  Setup(
    environment: setup_support.settings(),
    load: fn() { Ok(flow.Stored(dict.new(), [], 0, 0)) },
    store_checked: fn(_, _, _) { Ok(1) },
    probe: fn(_) { Ok(Nil) },
    probe_langfuse: fn(_) { Ok("123456789abcdef0123456789abcdef0") },
    restart: fn() { Nil },
  )
}

pub fn setup_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let setup = setup_fixture()
  let context =
    Context(
      ..context.build(database, support.configuration(), None),
      record: fn(_) { Ok(Nil) },
    )
    |> setup_support.with_setup(setup)
  let browser = api_session_support.sign_in(context)
  let unsigned = api_session_support.ask(browser, of.method, of.path)
  let signed = api_session_support.with_key(unsigned, browser.form_key)
  let auth = auth_answers(context, of, signed)
  let refused = setup_unavailable(context, setup, of, signed)

  let cannot_load = Setup(..setup, load: fn() { Error(flow.StoreDown) })
  let cannot_store =
    Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreFailed) })
  let no_answer =
    Setup(..setup, probe: fn(_) {
      Error(model_probe.BadAnswer("No model reply"))
    })
  let run = fn(setup, status, request) {
    calls.expect(setup_support.with_setup(context, setup), of, status, request)
  }
  let answers = case of.method, of.path {
    Get, "/api/v1/setup" -> [
      calls.expect(context, of, 200, signed),
      run(cannot_load, 503, signed),
    ]
    Post, "/api/v1/setup/check" -> {
      let request = calls.raw(signed, model)
      let passed = calls.expect(context, of, 200, request)
      let failed = run(no_answer, 200, request) |> expect_probe_failure
      assert openapi.at(openapi.parse(passed.1), ["ok"]) == openapi.Flag(True)
      assert openapi.at(openapi.parse(failed.1), ["ok"]) == openapi.Flag(False)
      [
        passed,
        failed,
        run(cannot_load, 503, request),
        ..write_errors(
          context,
          of,
          unsigned,
          signed,
          invalid_model,
          "KUMONREN_MODEL_URL",
        )
      ]
    }
    Put, "/api/v1/setup/model" -> {
      let request = calls.raw(signed, model)
      let changed =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreChanged) })
      [
        calls.expect(context, of, 202, request),
        run(changed, 409, request) |> expect_error("setup_changed"),
        run(no_answer, 422, request)
          |> expect_error("check_failed")
          |> expect_probe_failure,
        run(cannot_store, 503, request),
        ..write_errors(
          context,
          of,
          unsigned,
          signed,
          invalid_model,
          "KUMONREN_MODEL_URL",
        )
      ]
    }
    Put, "/api/v1/setup/chat" -> {
      let request = calls.raw(signed, "{\"kind\":\"none\"}")
      let changed =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreChanged) })
      let down =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreFailed) })
      [
        calls.expect(context, of, 202, request),
        run(changed, 409, request) |> expect_error("setup_changed"),
        run(down, 503, request) |> expect_error("try_again"),
        ..write_errors(
          context,
          of,
          unsigned,
          signed,
          "{\"kind\":\"telegram\"}",
          "KUMONREN_TELEGRAM_TOKEN",
        )
      ]
    }
    Put, "/api/v1/setup/media" -> {
      let request =
        calls.raw(signed, "{\"service\":\"speech\",\"enabled\":false}")
      let changed =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreChanged) })
      let down =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreFailed) })
      [
        calls.expect(context, of, 202, request),
        run(changed, 409, request) |> expect_error("setup_changed"),
        run(down, 503, request) |> expect_error("try_again"),
        ..write_errors(
          context,
          of,
          unsigned,
          signed,
          "{\"service\":\"speech\",\"enabled\":true,\"url\":\"http://unapproved.test/v1\",\"model\":\"voice\",\"voice\":\"sample\",\"key\":\"test-key\",\"price\":1}",
          "KUMONREN_SPEECH_URL",
        )
      ]
    }
    Put, "/api/v1/setup/langfuse" -> {
      let request = calls.raw(signed, langfuse)
      let changed =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreChanged) })
      let down =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreFailed) })
      let false_positive =
        Setup(..setup, probe_langfuse: fn(_) {
          Error(collector.InvalidAcknowledgement)
        })
      [
        calls.expect(context, of, 202, request),
        run(changed, 409, request) |> expect_error("setup_changed"),
        run(down, 503, request) |> expect_error("try_again"),
        run(false_positive, 422, request)
          |> expect_error("langfuse_invalid_acknowledgement"),
        ..write_errors(
          context,
          of,
          unsigned,
          signed,
          invalid_langfuse,
          "KUMONREN_LANGFUSE_URL",
        )
      ]
    }
    Delete, "/api/v1/setup/langfuse" -> {
      let changed =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreChanged) })
      let down =
        Setup(..setup, store_checked: fn(_, _, _) { Error(flow.StoreFailed) })
      [
        calls.expect(context, of, 202, signed),
        calls.expect(context, of, 403, unsigned)
          |> expect_error("invalid_form_key"),
        run(changed, 409, signed) |> expect_error("setup_changed"),
        run(down, 503, signed) |> expect_error("try_again"),
      ]
    }
    _, path -> panic as { "no calls test for " <> path }
  }
  calls.covered(of, list.flatten([auth, refused, answers]))
}

fn setup_unavailable(
  context: Context,
  setup: flow.Setup,
  of: Operation,
  signed: Request,
) -> List(#(Int, String)) {
  let without = fn(setting) {
    let environment = fn(name) {
      case name == setting {
        True -> None
        False -> setup.environment(name)
      }
    }
    setup_support.with_setup(context, Setup(..setup, environment:))
  }
  let #(company, browser, _) = api_session_support.company(context, "Ada")
  let non_local =
    api_session_support.ask(browser, of.method, of.path)
    |> api_session_support.with_key(browser.form_key)
  [
    calls.expect(without("KUMONREN_MODEL_SETUP"), of, 404, signed),
    calls.expect(without("KUMONREN_MCP_SECRET"), of, 404, signed),
    calls.expect(company, of, 404, non_local),
  ]
}

fn write_errors(
  context: Context,
  of: Operation,
  unsigned: Request,
  signed: Request,
  invalid: String,
  field: String,
) -> List(#(Int, String)) {
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let invalid_utf8 =
    simulate.bit_array_body(signed, <<255>>)
    |> simulate.header("content-type", "application/json")
  let limit =
    openapi.description(of)
    |> openapi.at(["requestBody", "x-max-body-bytes"])
    |> openapi.number
  let body = "{}"
  let at_limit = body <> string.repeat(" ", limit - string.code_unit_size(body))
  let invalid_setting = try(422, calls.raw(signed, invalid))
  assert openapi.at(openapi.parse(invalid_setting.1), ["field"])
    == openapi.Text(field)
  [
    try(403, calls.raw(unsigned, body)) |> expect_error("invalid_form_key"),
    try(400, calls.raw(signed, "{")),
    try(400, invalid_utf8),
    try(413, calls.raw(signed, at_limit <> " ")),
    // At the limit, the decoder (not the router's size cap) rejects the body.
    try(422, calls.raw(signed, at_limit)) |> expect_error("invalid_body"),
    try(415, simulate.string_body(signed, body)),
    invalid_setting |> expect_error("invalid"),
  ]
}

pub fn team_status(of: Operation) -> Nil {
  use database <- support.with_database
  let setup = setup_fixture()
  let base = context.build(database, support.configuration(), None)
  let #(company, admin, id) = api_session_support.company(base, "Admin")
  let #(_, member, _) = api_session_support.company(base, "Member")
  let store = rights.postgres(database)
  let assert Ok(_) = rights.first_administrator(store, person: id)
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      rights.remove_person(store, member: id, by: "installation")
  })
  let configured = fn(value) {
    let environment = fn(name) {
      case name {
        "KUMONREN_TEAM_SETUP" -> value
        "KUMONREN_MODEL_SETUP" -> None
        _ -> setup.environment(name)
      }
    }
    setup_support.with_setup(company, Setup(..setup, environment:))
  }
  let enabled = configured(Some("public_address, chat,chat,unexpected-setting"))
  envoy.set("KUMONREN_ADMISION", "a-secret-perhaps")
  use <- exception.defer(fn() { envoy.unset("KUMONREN_ADMISION") })
  let request = api_session_support.ask(admin, Get, of.path)
  let answer = calls.expect(enabled, of, 200, request)
  let details = openapi.parse(answer.1)
  assert openapi.at(details, ["skipped"]) |> openapi.texts
    == ["chat", "public_address"]
  assert !string.contains(answer.1, "unexpected-setting")
  // The name of a setting that nothing reads is told and its value is not.
  assert openapi.at(details, ["unknown_settings"])
    |> openapi.texts
    |> list.contains("KUMONREN_ADMISION")
  assert !string.contains(answer.1, "a-secret-perhaps")
  let complete = calls.expect(configured(Some("")), of, 200, request)
  let details = openapi.parse(complete.1)
  assert openapi.at(details, ["skipped"]) |> openapi.texts == []
  assert openapi.at(details, ["not_checked"]) |> openapi.texts == ["sign_in"]
  let assert_availability = fn(context, browser, available) {
    let #(status, body) =
      support.send(context, api_session_support.ask(browser, Get, "/api/v1/me"))
    assert status == 200
    let me = openapi.parse(body)
    assert openapi.get(me, ["team_setup_available"])
      == Some(openapi.Flag(available))
    assert openapi.get(me, ["setup_available"]) == Some(openapi.Flag(False))
  }
  assert_availability(enabled, admin, True)
  assert_availability(enabled, member, False)
  assert_availability(configured(None), admin, False)

  let key = key_support.key(enabled, id)
  assert key_support.read(enabled, key, "setup/status")
    == key_support.problem("not_for_keys", 401)
  let auth = auth_answers(enabled, of, request)
  calls.covered(of, [
    answer,
    complete,
    calls.expect(
      enabled,
      of,
      403,
      api_session_support.ask(member, Get, of.path),
    ),
    calls.expect(configured(None), of, 404, request),
    ..auth
  ])
}

pub fn version(of: Operation) -> Nil {
  use database <- support.with_database
  let setup = setup_fixture()
  let context =
    context.build(database, support.configuration(), None)
    |> setup_support.with_setup(setup)
  let with_version = fn(url) {
    let environment = fn(name) {
      case name {
        "KUMONREN_VERSION" -> Some("1.0.0")
        "KUMONREN_UPDATE_URL" -> Some(url)
        _ -> setup.environment(name)
      }
    }
    setup_support.with_setup(context, Setup(..setup, environment:))
  }
  let enabled = with_version("https://updates.example.test/latest")
  let browser = api_session_support.sign_in(context)
  let request = api_session_support.ask(browser, Get, of.path)
  let auth = auth_answers(enabled, of, request)
  let #(company, browser, _) = api_session_support.company(enabled, "Ada")
  let non_local =
    calls.expect(
      company,
      of,
      404,
      api_session_support.ask(browser, Get, of.path),
    )
  let missing_version = calls.expect(context, of, 404, request)

  let assert Ok(original) = installation.latest(database)
  use <- exception.defer(fn() {
    assert installation.keep_latest(database, original) == Ok(Nil)
  })
  assert installation.keep_latest(database, "") == Ok(Nil)
  let unknown = calls.expect(enabled, of, 200, request)
  assert openapi.at(openapi.parse(unknown.1), ["latest"]) == openapi.Null

  assert installation.keep_latest(database, "2.0.0") == Ok(Nil)
  let known = calls.expect(enabled, of, 200, request)
  let details = openapi.parse(known.1)
  assert openapi.at(details, ["installed"]) == openapi.Text("1.0.0")
  assert openapi.at(details, ["latest"]) == openapi.Text("2.0.0")

  let no_url = calls.expect(with_version(""), of, 200, request)
  assert openapi.at(openapi.parse(no_url.1), ["latest"]) == openapi.Null
  calls.covered(of, [non_local, missing_version, unknown, known, no_url, ..auth])
}

fn auth_answers(
  context: Context,
  of: Operation,
  signed: Request,
) -> List(#(Int, String)) {
  let request = simulate.request(of.method, of.path)
  let unauthorized =
    calls.expect(context, of, 401, request) |> expect_error("unauthorized")
  let unavailable =
    broken.database_away(context, fn(away) {
      calls.expect(away, of, 503, signed) |> expect_error("try_again")
    })
  use defect <- broken.database_defect(context)
  [
    unauthorized,
    unavailable,
    calls.expect(defect, of, 500, signed) |> expect_error("internal"),
  ]
}

fn expect_error(answer: #(Int, String), code: String) -> #(Int, String) {
  assert openapi.at(openapi.parse(answer.1), ["error"]) == openapi.Text(code)
  answer
}

fn expect_probe_failure(answer: #(Int, String)) -> #(Int, String) {
  let body = openapi.parse(answer.1)
  assert openapi.at(body, ["category"]) == openapi.Text("bad_answer")
  assert openapi.at(body, ["detail"]) == openapi.Text("No model reply")
  answer
}
