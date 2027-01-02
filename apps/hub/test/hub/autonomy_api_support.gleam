//// Browser requests for a person's own autonomy settings.

import gleam/http.{type Method, Get, Put}
import gleam/json.{type Json}
import gleam/option.{None}
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/context.{type Context, Context}
import hub/support
import wisp.{type Request}
import wisp/simulate

pub fn with_hub(run: fn(Context, Browser) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, browser, _) =
    api_session_support.company(support.hub(database, None), "Ada")
  run(Context(..context, autonomy: autonomy.Full), browser)
}

pub fn change(
  browser: Browser,
  method: Method,
  path: String,
  fields: List(#(String, Json)),
) -> Request {
  api_session_support.ask(browser, method, "/api/v1/" <> path)
  |> api_session_support.with_key(browser.form_key)
  |> simulate.json_body(json.object(fields))
}

pub fn read(context: Context, browser: Browser, path: String) -> String {
  let request = api_session_support.ask(browser, Get, "/api/v1/" <> path)
  let assert #(200, body) = support.send(context, request)
  body
}

pub fn set_aspect(
  context: Context,
  browser: Browser,
  id: String,
  value: String,
) -> #(Int, String) {
  let fields = [#("value", json.string(value))]
  support.send(context, change(browser, Put, "autonomy/aspects/" <> id, fields))
}

pub fn set_mode(
  context: Context,
  browser: Browser,
  mode: String,
) -> #(Int, String) {
  let fields = [#("mode", json.string(mode))]
  support.send(context, change(browser, Put, "autonomy/mode", fields))
}
