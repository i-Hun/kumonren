//// Copied conversation history as seen through /mcp.

import gleam/dynamic/decode
import gleam/http.{Post}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import hub/api_session_support as browser
import hub/context.{type Context}
import hub/support
import identity
import sessions
import wisp.{type Request}
import wisp/simulate

fn as_browser(request: Request, user: browser.Browser) -> Request {
  request
  |> browser.with_cookie(user.cookie)
  |> browser.with_key(user.form_key)
}

fn branch(
  context: Context,
  user: browser.Browser,
  path: String,
  from: String,
) -> String {
  let request =
    support.post(path <> "/branch", "", from, [
      #("sequence", json.int(1)),
      #("from", json.string(from)),
    ])
    |> as_browser(user)
  let #(status, body) = support.send(context, request)
  assert status == 201 as body
  support.text_of(body, "name")
}

fn transcript(
  context: Context,
  tool: String,
  name: String,
  arguments: List(#(String, Json)),
) -> String {
  let request =
    simulate.request(Post, "/mcp")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(
      json.object([
        #("jsonrpc", json.string("2.0")),
        #("id", json.int(1)),
        #("method", json.string("tools/call")),
        #(
          "params",
          json.object([
            #("name", json.string(tool)),
            #(
              "arguments",
              json.object([#("conversation", json.string(name)), ..arguments]),
            ),
          ]),
        ),
      ]),
    )
  let #(status, body) = support.send(context, request)
  assert status == 200 as body
  let decoder = {
    use failed <- decode.subfield(["result", "isError"], decode.bool)
    use content <- decode.subfield(
      ["result", "content"],
      decode.list(decode.at(["text"], decode.string)),
    )
    decode.success(#(failed, content))
  }
  let assert Ok(#(False, [said])) = json.parse(body, decoder) as body
  said
}

fn messages() -> decode.Decoder(
  List(#(String, String, Option(String), Option(String))),
) {
  let fields = {
    use text <- decode.field("text", decode.string)
    use state <- decode.field("state", decode.string)
    use answer <- decode.optional_field(
      "answer",
      None,
      decode.map(decode.string, Some),
    )
    use notice <- decode.optional_field(
      "attachment_notice",
      None,
      decode.map(decode.string, Some),
    )
    decode.success(#(text, state, answer, notice))
  }
  decode.at(["messages"], decode.list(fields))
}

fn with_history(run: fn(Context, String, String, String) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let user = browser.sign_in(context)
  let question = support.fresh("question")
  let path = "/api/v1/sessions/" <> question
  let request =
    browser.message(user, question, question) |> browser.with_key(user.form_key)
  let assert #(202, _) = support.send(context, request)
  let #(_, claimed) = support.claim_until(context, question, 1000)
  let turn = support.text_of(claimed, "turn_id")
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      support.text_of(claimed, "token"),
      turn,
    )
  assert sessions.complete_turn(
      context.turns,
      turn,
      grant.claim_number,
      "Public answer",
      "Private draft",
    )
    == Ok(sessions.Completed)
  let user_cut = branch(context, user, path, "user")
  let assistant_cut = branch(context, user, path, "assistant")
  run(context, question, user_cut, assistant_cut)
}

pub fn read_shows_copied_history_as_done_without_turn_handles_test() -> Nil {
  use context, question, user_cut, assistant_cut <- with_history
  let user = transcript(context, "read", user_cut, [])
  let assistant = transcript(context, "read", assistant_cut, [])
  assert json.parse(assistant, messages())
    == Ok([#(question, "done", Some("Public answer"), None)])
  assert json.parse(user, messages()) == Ok([#(question, "done", None, None)])
  assert !string.contains(user, "\"turn_id\"")
  assert !string.contains(assistant, "\"turn_id\"")
  assert !string.contains(assistant, "Private draft")
}

pub fn wait_returns_settled_copied_history_without_turn_handles_test() -> Nil {
  use context, question, user_cut, assistant_cut <- with_history
  let wait = [#("seconds", json.int(3))]
  let before = timestamp.system_time()
  let user = transcript(context, "wait", user_cut, wait)
  let assistant = transcript(context, "wait", assistant_cut, wait)
  assert json.parse(assistant, messages())
    == Ok([#(question, "done", Some("Public answer"), None)])
  assert json.parse(user, messages()) == Ok([#(question, "done", None, None)])
  assert !string.contains(user, "\"turn_id\"")
  assert !string.contains(assistant, "\"turn_id\"")
  assert timestamp.difference(before, timestamp.system_time())
    |> duration.to_seconds
    <. 2.0
}

pub fn read_and_wait_show_an_inert_notice_instead_of_copied_files_test() -> Nil {
  use database <- support.with_database
  let context =
    support.hub(database, None)
    |> support.in_sandbox(support.fresh("attachment-box"))
  let user = browser.sign_in(context)
  let path = "/api/v1/sessions/" <> support.fresh("attachment")
  let upload =
    simulate.request(Post, path <> "/files?name=source-only.txt")
    |> simulate.bit_array_body(<<"source-only content":utf8>>)
    |> as_browser(user)
  let assert #(200, file) = support.send(context, upload)
  let file_id = support.text_of(file, "id")
  let request =
    support.post(path <> "/messages", "", "attachment", [
      #("text", json.string("")),
      #("files", json.array([file_id], json.string)),
    ])
    |> as_browser(user)
  let assert #(202, _) = support.send(context, request)
  let destination = branch(context, user, path, "user")
  use tool <- list.each(["read", "wait"])
  let copied = transcript(context, tool, destination, [])
  assert json.parse(copied, messages())
    == Ok([
      #(
        "",
        "done",
        None,
        Some(
          "A message containing only attachments was here; no files were copied.",
        ),
      ),
    ])
  assert !string.contains(copied, "\"turn_id\"")
  assert !string.contains(copied, file_id)
  assert !string.contains(copied, "source-only")
}
