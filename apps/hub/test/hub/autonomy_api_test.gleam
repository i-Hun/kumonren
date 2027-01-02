//// A person reads and changes how much their agent decides, in
//// their own browser only.

import audit
import autonomy_store
import gleam/dict
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/autonomy_api_support as settings
import hub/company_people
import hub/context.{type Context, Context}
import hub/erase
import hub/key_support
import hub/support
import people
import person_autonomy
import wisp.{type Request}
import wisp/simulate

fn send(context: Context, request: Request) -> #(Int, String) {
  support.send(context, request)
}

fn set_tool(
  context: Context,
  browser: Browser,
  name: String,
  value: Json,
) -> #(Int, String) {
  let fields = [#("tool", json.string(name)), #("value", value)]
  send(context, settings.change(browser, Put, "autonomy/tools", fields))
}

fn has_mode_reset_overrides(body: String) -> Bool {
  let assert Ok(flag) =
    json.parse(body, decode.at(["hasModeResetOverrides"], decode.bool))
  flag
}

pub fn a_person_changes_their_autonomy_test() -> Nil {
  use context, ada <- settings.with_hub
  assert string.starts_with(
    settings.read(context, ada, "autonomy"),
    "{\"mode\":\"full\",\"changes\":0,",
  )
  assert settings.set_mode(context, ada, "limited") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.starts_with(shown, "{\"mode\":\"limited\",\"changes\":0,")
  assert string.contains(
    shown,
    "{\"id\":\"stuck\",\"group\":\"cards\",\"value\":\"ask\",\"changed\":false,\"locked\":null}",
  )
  assert settings.set_aspect(context, ada, "stuck", "agent") == #(204, "")
  assert set_tool(context, ada, "a/asks", json.string("ask")) == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(shown, "\"changes\":1,")
  assert string.contains(
    shown,
    "\"id\":\"stuck\",\"group\":\"cards\",\"value\":\"agent\",\"changed\":true",
  )
  assert string.contains(
    shown,
    "\"tools\":[{\"tool\":\"a/asks\",\"value\":\"ask\"}]",
  )
  assert settings.set_aspect(context, ada, "review", "ask") == #(204, "")
  assert set_tool(context, ada, "a/free", json.string("agent")) == #(204, "")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    "\"changes\":2,",
  )
  assert send(context, settings.change(ada, Delete, "autonomy/changes", []))
    == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(shown, "\"changes\":0,")
  assert string.contains(shown, "{\"tool\":\"a/asks\",\"value\":\"ask\"}")
  assert string.contains(shown, "{\"tool\":\"a/free\",\"value\":\"agent\"}")
  assert set_tool(context, ada, "a/asks", json.null()) == #(204, "")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    "\"tools\":[{\"tool\":\"a/free\",\"value\":\"agent\"}]",
  )
  assert set_tool(context, ada, "a/free", json.null()) == #(204, "")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    "\"tools\":[]",
  )
  assert settings.set_mode(context, ada, "yolo") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.starts_with(shown, "{\"mode\":\"yolo\",")
  assert !string.contains(shown, "\"value\":\"ask\"")
}

pub fn yolo_keeps_aspects_that_ask_and_drops_permissive_overrides_test() -> Nil {
  use context, ada <- settings.with_hub
  assert settings.set_aspect(context, ada, "stuck", "ask") == #(204, "")
  assert settings.set_aspect(context, ada, "sched", "ask") == #(204, "")
  assert settings.set_mode(context, ada, "limited") == #(204, "")
  assert settings.set_aspect(context, ada, "final", "agent") == #(204, "")
  assert settings.set_mode(context, ada, "yolo") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.starts_with(shown, "{\"mode\":\"yolo\",")
  assert string.contains(shown, "\"changes\":2,")
  assert string.contains(
    shown,
    "\"id\":\"stuck\",\"group\":\"cards\",\"value\":\"ask\",\"changed\":true",
  )
  assert string.contains(
    shown,
    "\"id\":\"sched\",\"group\":\"conversations\",\"value\":\"ask\",\"changed\":true",
  )
  assert !has_mode_reset_overrides(shown)
}

pub fn yolo_keeps_tools_that_ask_and_drops_permissive_rules_test() -> Nil {
  use context, ada <- settings.with_hub
  assert set_tool(context, ada, "a/asks", json.string("ask")) == #(204, "")
  assert set_tool(context, ada, "a/free", json.string("agent")) == #(204, "")
  let held = settings.read(context, ada, "autonomy")
  assert settings.set_mode(context, ada, "yolo") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(
    shown,
    "\"tools\":[{\"tool\":\"a/asks\",\"value\":\"ask\"}]",
  )
  assert has_mode_reset_overrides(held)
  assert !has_mode_reset_overrides(shown)
}

pub fn a_default_ask_can_be_explicit_and_reset_on_its_own_test() -> Nil {
  use context, ada <- settings.with_hub
  assert settings.set_mode(context, ada, "limited") == #(204, "")
  assert settings.set_aspect(context, ada, "review", "ask") == #(204, "")
  assert settings.set_aspect(context, ada, "final", "ask") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(shown, "\"changes\":2,")
  assert string.contains(
    shown,
    "\"id\":\"review\",\"group\":\"cards\",\"value\":\"ask\",\"changed\":true",
  )
  let reset = [#("value", json.null())]
  assert send(
      context,
      settings.change(ada, Put, "autonomy/aspects/review", reset),
    )
    == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(shown, "\"changes\":1,")
  assert string.contains(
    shown,
    "\"id\":\"review\",\"group\":\"cards\",\"value\":\"ask\",\"changed\":false",
  )
  assert string.contains(
    shown,
    "\"id\":\"final\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":true",
  )
}

pub fn browser_and_send_rules_use_the_names_of_the_tools_test() -> Nil {
  use context, ada <- settings.with_hub
  use name <- list.each([
    "send", "browser_open", "browser_read", "browser_click", "browser_type",
    "browser_screenshot", "browser_sign_in",
  ])
  let fields = [#("tool", json.string(name)), #("value", json.string("ask"))]
  assert send(context, settings.change(ada, Put, "autonomy/tools", fields))
    == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(
    shown,
    "{\"tool\":\"" <> name <> "\",\"value\":\"ask\"}",
  )
}

pub fn a_change_is_in_the_action_log_test() -> Nil {
  use context, ada <- settings.with_hub
  use mode <- list.each(["limited", "full", "yolo"])
  let start = log.mark(context.database)
  assert settings.set_mode(context, ada, mode) == #(204, "")
  let assert [entry] =
    log.targeting(log.after(context.database, start), "autonomy/mode")
  assert entry.action.name == "autonomy.mode_changed"
  assert entry.action.outcome == audit.Done
  assert dict.to_list(entry.action.facts) == [#("mode", audit.Code(mode))]
}

pub fn a_rejected_mode_change_is_not_logged_as_done_test() -> Nil {
  use context, ada <- settings.with_hub
  // "ask" is a conversation mode, not a personal mode.
  let invalid =
    settings.change(ada, Put, "autonomy/mode", [#("mode", json.string("ask"))])
  let without_key =
    api_session_support.ask(ada, Put, "/api/v1/autonomy/mode")
    |> simulate.json_body(json.object([#("mode", json.string("limited"))]))
  use #(request, expected) <- list.each([
    #(invalid, #(422, "{\"error\":\"invalid_body\"}")),
    #(without_key, #(403, "{\"error\":\"invalid_form_key\"}")),
  ])
  let start = log.mark(context.database)
  assert send(context, request) == expected
  let successful =
    log.targeting(log.after(context.database, start), "autonomy/mode")
    |> list.filter(fn(entry) { entry.action.outcome == audit.Done })
  assert successful == []
}

pub fn neither_a_token_nor_a_key_reaches_it_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let owner = company_people.someone(database, "Ann")
  let key = key_support.key(context, owner.id)
  let paths = [
    #(Get, "autonomy"),
    #(Put, "autonomy/mode"),
    #(Put, "autonomy/aspects/stuck"),
    #(Delete, "autonomy/changes"),
    #(Put, "autonomy/tools"),
    #(Get, "sessions/x/autonomy"),
    #(Put, "sessions/x/autonomy"),
  ]
  use #(method, path) <- list.each(paths)
  let token =
    simulate.request(method, "/api/v1/" <> path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  assert send(context, token) == #(403, "{\"error\":\"browser_only\"}")
  assert send(context, key_support.request(key, method, path))
    == key_support.problem("not_for_keys", 401)
}

pub fn the_company_limit_refuses_and_shows_why_test() -> Nil {
  use context, ada <- settings.with_hub
  let context = Context(..context, autonomy: autonomy.Reversible)
  assert settings.set_aspect(context, ada, "send", "agent")
    == #(409, "{\"error\":\"locked\"}")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    "\"id\":\"send\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":false,\"locked\":\"Set by your company\"",
  )
}

pub fn a_company_lock_does_not_hide_an_override_from_the_mode_reset_test() -> Nil {
  use context, ada <- settings.with_hub
  assert settings.set_mode(context, ada, "limited") == #(204, "")
  assert settings.set_aspect(context, ada, "final", "agent") == #(204, "")
  let locked = Context(..context, autonomy: autonomy.Reversible)
  let shown = settings.read(locked, ada, "autonomy")
  assert string.contains(
    shown,
    "\"id\":\"final\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":true,\"locked\":\"Set by your company\"",
  )
  assert has_mode_reset_overrides(shown)
  assert settings.set_mode(locked, ada, "full") == #(204, "")
  let shown = settings.read(context, ada, "autonomy")
  assert string.contains(
    shown,
    "\"id\":\"final\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":false",
  )
  assert !has_mode_reset_overrides(shown)
}

/// Critical actions still ask, even when the person chooses Yolo.
pub fn a_company_can_keep_critical_actions_asked_test() -> Nil {
  use context, ada <- settings.with_hub
  let context = Context(..context, autonomy: autonomy.Critical)
  assert settings.set_mode(context, ada, "yolo") == #(204, "")
  assert settings.set_aspect(context, ada, "final", "agent")
    == #(409, "{\"error\":\"locked\"}")
  assert settings.set_aspect(context, ada, "machine", "agent")
    == #(409, "{\"error\":\"locked\"}")
  assert settings.set_aspect(context, ada, "send", "agent") == #(204, "")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    "\"id\":\"final\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":false,\"locked\":\"Set by your company\"",
  )
}

pub fn a_saved_aspect_can_be_reset_when_the_company_locks_it_test() -> Nil {
  use context, ada <- settings.with_hub
  assert settings.set_aspect(context, ada, "final", "ask") == #(204, "")
  let context = Context(..context, autonomy: autonomy.Reversible)
  let final =
    "\"id\":\"final\",\"group\":\"outside\",\"value\":\"ask\",\"changed\":"
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    final <> "true,\"locked\":",
  )
  let reset = [#("value", json.null())]
  assert send(
      context,
      settings.change(ada, Put, "autonomy/aspects/final", reset),
    )
    == #(204, "")
  assert string.contains(
    settings.read(context, ada, "autonomy"),
    final <> "false,\"locked\":",
  )
}

pub fn only_the_owner_gives_a_conversation_its_mode_test() -> Nil {
  use context, ada <- settings.with_hub
  let name = support.fresh("s")
  let message =
    api_session_support.message(ada, name, "Hello")
    |> api_session_support.with_key(ada.form_key)
  let assert #(202, _) = send(context, message)
  let path = "sessions/" <> name <> "/autonomy"
  assert settings.read(context, ada, path)
    == "{\"mode\":null,\"choices\":[\"limited\",\"full\",\"yolo\",\"ask\"]}"
  let ask = [#("mode", json.string("ask"))]
  assert send(context, settings.change(ada, Put, path, ask)) == #(204, "")
  assert settings.read(context, ada, path)
    == "{\"mode\":\"ask\",\"choices\":[\"limited\",\"full\",\"yolo\",\"ask\"]}"
  assert send(
      context,
      settings.change(ada, Put, path, [#("mode", json.null())]),
    )
    == #(204, "")
  assert settings.read(context, ada, path)
    == "{\"mode\":null,\"choices\":[\"limited\",\"full\",\"yolo\",\"ask\"]}"
  // Signing Bob in puts his provider in place, which does not know Ada.
  let #(context, bob, _) = api_session_support.company(context, "Bob")
  let unknown = #(404, "{\"error\":\"unknown_session\"}")
  assert send(context, settings.change(bob, Put, path, ask)) == unknown
  assert send(context, api_session_support.ask(bob, Get, "/api/v1/" <> path))
    == unknown
}

pub fn erasure_takes_the_settings_of_the_person_test() -> Nil {
  use database <- support.with_database
  let #(context, ada, id) =
    api_session_support.company(support.hub(database, None), "Ada")
  let name = support.fresh("s")
  let message =
    api_session_support.message(ada, name, "Hello")
    |> api_session_support.with_key(ada.form_key)
  let assert #(202, _) = send(context, message)
  let path = "sessions/" <> name <> "/autonomy"
  let ask = [#("mode", json.string("ask"))]
  assert send(context, settings.change(ada, Put, path, ask)) == #(204, "")
  assert settings.set_mode(context, ada, "yolo") == #(204, "")
  let assert Ok(Nil) = people.disable(context.people, id, audit.Installation)
  let assert Ok(1) =
    erase.person(database, context.turns, id, by: audit.Installation)
  let assert Ok(settings) = autonomy_store.settings(database, person: id)
  assert settings.mode == person_autonomy.default_mode
}

/// Whoever has a working token or key cannot be a stranger, so each of their
/// refusals counts.
pub fn a_refused_token_or_key_is_in_the_log_every_time_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let owner = company_people.someone(database, "Ann")
  let key = key_support.key(context, owner.id)
  let token =
    simulate.request(Get, "/api/v1/autonomy")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  let program = key_support.request(key, Get, "autonomy")
  let start = log.mark(database)
  list.each([token, token, program, program], send(context, _))
  let entries = log.targeting(log.after(database, start), "api")
  let denied = fn(name) { #(name, audit.Anonymous, None, audit.Denied) }
  assert log.who(entries)
    == [
      denied("autonomy.refused"),
      denied("autonomy.refused"),
      denied("key.refused"),
      denied("key.refused"),
    ]
}
