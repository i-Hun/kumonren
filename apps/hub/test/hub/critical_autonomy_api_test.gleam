//// Changing the installation limit does not erase the settings of a person.

import gleam/http.{Put}
import gleam/json
import gleam/list
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/autonomy_api_support as settings
import hub/context.{type Context, Context}
import hub/openapi.{Array, Flag, Null, Text} as doc
import hub/stuck_support.{Owner} as board
import hub/support

fn choose_yolo(context: Context, browser: Browser) -> String {
  let name = support.fresh("chat")
  let request =
    api_session_support.message(browser, name, "Hello")
    |> api_session_support.with_key(browser.form_key)
  let assert #(202, _) = support.send(context, request)
  let path = "sessions/" <> name <> "/autonomy"
  let request =
    settings.change(browser, Put, path, [#("mode", json.string("yolo"))])
  assert support.send(context, request) == #(204, "")
  path
}

fn yolo_keeps_noncritical_choices(context: Context, browser: Browser) -> Nil {
  let shown = settings.read(context, browser, "autonomy") |> doc.parse
  assert doc.at(shown, ["mode"]) == Text("yolo")
  let assert Array(aspects) = doc.at(shown, ["aspects"])
  use #(id, expected, lock) <- list.each([
    #("final", Text("ask"), Text("Set by your company")),
    #("machine", Text("ask"), Text("Set by your company")),
    #("send", Text("agent"), Null),
    #("review", Text("agent"), Null),
  ])
  let assert Ok(aspect) =
    list.find(aspects, fn(one) { doc.at(one, ["id"]) == Text(id) })
  assert doc.at(aspect, ["value"]) == expected
  assert doc.at(aspect, ["locked"]) == lock
}

pub fn existing_personal_and_conversation_yolo_keep_their_choices_test() -> Nil {
  use context, browser <- settings.with_hub
  assert settings.set_mode(context, browser, "yolo") == #(204, "")
  let path = choose_yolo(context, browser)
  let critical = Context(..context, autonomy: autonomy.Critical)
  assert doc.at(doc.parse(settings.read(critical, browser, path)), ["mode"])
    == Text("yolo")
  yolo_keeps_noncritical_choices(critical, browser)
}

pub fn new_personal_and_conversation_yolo_keep_their_choices_test() -> Nil {
  use context, browser <- settings.with_hub
  let critical = Context(..context, autonomy: autonomy.Critical)
  assert settings.set_mode(critical, browser, "yolo") == #(204, "")
  let path = choose_yolo(critical, browser)
  assert doc.at(doc.parse(settings.read(critical, browser, path)), ["mode"])
    == Text("yolo")
  yolo_keeps_noncritical_choices(critical, browser)
}

pub fn saved_permissions_are_held_but_can_be_reset_under_critical_test() -> Nil {
  use context, browser <- settings.with_hub
  let critical = Context(..context, autonomy: autonomy.Critical)
  use id <- list.each(["final", "machine"])
  assert settings.set_aspect(context, browser, id, "agent") == #(204, "")
  let value = fn(context) {
    let shown = settings.read(context, browser, "autonomy") |> doc.parse
    let assert Array(aspects) = doc.at(shown, ["aspects"])
    let assert Ok(aspect) =
      list.find(aspects, fn(one) { doc.at(one, ["id"]) == Text(id) })
    #(doc.at(aspect, ["value"]), doc.at(aspect, ["changed"]))
  }
  assert value(critical) == #(Text("ask"), Flag(True))
  assert value(context) == #(Text("agent"), Flag(True))
  let reset =
    settings.change(browser, Put, "autonomy/aspects/" <> id, [
      #("value", json.null()),
    ])
  assert support.send(critical, reset) == #(204, "")
  assert value(context) == #(Text("ask"), Flag(False))
}

pub fn a_personal_card_reports_critical_as_its_effective_limit_test() -> Nil {
  use owner <- board.with_newcomer
  let context = Context(..owner.context, autonomy: autonomy.Critical)
  let owner = Owner(..owner, context:)
  let #(_, ids) = board.made(owner, [support.fresh("card")])
  let assert [id] = ids
  let shown = board.history(owner, id) |> doc.parse
  assert doc.at(shown, ["autonomy", "installation"]) == Text("critical")
  assert doc.at(shown, ["autonomy", "team"]) == Null
  assert doc.at(shown, ["autonomy", "card"]) == Null
  assert doc.at(shown, ["autonomy", "effective"]) == Text("critical")
}
