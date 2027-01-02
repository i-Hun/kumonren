import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/support
import pog
import simplifile
import wisp/simulate

pub fn changing_modes_clears_an_unknown_agent_aspect_but_keeps_an_unknown_ask_test() -> Nil {
  use database <- support.with_database
  let #(context, browser, person) =
    api_session_support.company(support.hub(database, None), "Ada")
  let assert Ok(insert) =
    simplifile.read(
      "../../packages/autonomy/test/autonomy/sql/insert_unknown_aspects.sql",
    )
  let assert Ok(_) =
    pog.query(insert)
    |> pog.parameter(pog.text(person))
    |> pog.execute(database)

  let read = fn() {
    let request = api_session_support.ask(browser, Get, "/api/v1/autonomy")
    let assert #(200, body) = support.send(context, request)
    let assert Ok(resets) =
      json.parse(body, decode.at(["hasModeResetOverrides"], decode.bool))
    assert !string.contains(body, "future-agent-aspect")
    assert !string.contains(body, "future-ask-aspect")
    resets
  }
  assert read()

  let request =
    api_session_support.ask(browser, Put, "/api/v1/autonomy/mode")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.json_body(json.object([#("mode", json.string("yolo"))]))
  assert support.send(context, request) == #(204, "")
  assert !read()

  let assert Ok(select) =
    simplifile.read(
      "../../packages/autonomy/test/autonomy/sql/stored_aspects.sql",
    )
  let row = {
    use aspect <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    decode.success(#(aspect, value))
  }
  let assert Ok(stored) =
    pog.query(select)
    |> pog.parameter(pog.text(person))
    |> pog.returning(row)
    |> pog.execute(database)
  assert stored.rows == [#("future-ask-aspect", "ask")]
}
