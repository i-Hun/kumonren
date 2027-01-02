//// Server results of earlier turns, listed and read over the engine's routes.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/api_session_support as browser
import hub/context.{type Context, Context}
import hub/earlier_results
import hub/history_wire.{type Listed, Listed}
import hub/mcp/personal_keys_test
import hub/mcp/tools_support.{type Hub}
import hub/send_support
import hub/support.{type Turn}
import identity
import mcp_hub

const unknown = #(404, "{\"error\":\"unknown_result\"}")

const nothing = #(200, "{\"results\":[]}")

/// Over 20_000 bytes before the mark, with what JSON escapes and what takes
/// more than one byte.
fn content() -> String {
  string.repeat("line й€𝄞 \"q\" \\ \t\u{0001}\n", 1200) <> "TAIL-MARKER-7f3a"
}

fn events(turn_context: Context, turn: Turn, key: String, list: Json) -> Nil {
  let assert #(200, _) =
    support.call(turn_context, turn, turn.token, "events", key, [
      #("events", list),
    ])
  Nil
}

fn arguments(hub: Hub, tool: String, given: String) -> String {
  "{\"tool\":\""
  <> hub.server
  <> "/"
  <> tool
  <> "\",\"arguments\":"
  <> given
  <> "}"
}

/// The journal of a turn whose one call gave `text`.
fn record(
  hub: Hub,
  turn: Turn,
  name: String,
  id: String,
  tool: String,
  text: String,
) -> Nil {
  let call = history.ToolCall(id, name, arguments(hub, tool, "{}"))
  let messages =
    history_wire.messages([
      history.User("task"),
      history.ModelReply("", "", [call]),
      history.ToolResult(id, text, None),
    ])
  events(hub.context, turn, "k", messages)
}

/// A call through the hub and the gateway, and what the model was given.
fn answered(hub: Hub, turn: Turn, id: String, tool: String) -> String {
  send_support.content(tools_support.call(hub, turn, id, tool, "{}"))
}

/// A server that answers this text.
fn saying(text: String) -> tools_support.Answers {
  let part =
    json.object([#("type", json.string("text")), #("text", json.string(text))])
  let result =
    json.object([#("content", json.preprocessed_array([part]))])
    |> json.to_string
  tools_support.Says("\"result\":" <> result)
}

fn finish(context: Context, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "f", [
      #("code", json.string("stopped")),
    ])
  Nil
}

/// The next turn of the same conversation.
fn next(context: Context, session: String) -> Turn {
  let question = support.fresh("again")
  let path = "/api/v1/sessions/" <> session <> "/messages"
  let request =
    support.post(path, support.access_token, question, [
      #("text", json.string(question)),
    ])
  let assert #(202, _) = support.send(context, request)
  let #(key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key: key,
  )
}

fn list_results(context: Context, turn: Turn) -> #(Int, String) {
  support.call(context, turn, turn.token, "list-results", "l", [])
}

fn read(
  context: Context,
  turn: Turn,
  number: Int,
  offset: Int,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "read-result", "r", [
    #("result", json.int(number)),
    #("offset", json.int(offset)),
  ])
}

fn number_of(listed: #(Int, String)) -> Int {
  let row = decode.at(["result"], decode.int)
  let assert #(200, body) = listed
  let assert Ok([number]) =
    json.parse(body, decode.at(["results"], decode.list(row)))
  number
}

/// More than the line with the offsets takes.
const footer_bytes = 100

fn read_all(
  context: Context,
  turn: Turn,
  number: Int,
  offset: Int,
  limit: Int,
  pages: String,
) -> String {
  let assert #(200, body) = read(context, turn, number, offset)
  // The engine gives the model the text and a short line after it, and the
  // working copy never cuts the middle out of that.
  let content = support.text_of(body, "content")
  assert bit_array.byte_size(<<content:utf8>>) + footer_bytes <= limit
  let pages = pages <> content
  let assert Ok(next) =
    json.parse(body, decode.at(["next"], decode.optional(decode.int)))
  case next {
    Some(next) -> {
      assert next > offset
      read_all(context, turn, number, next, limit, pages)
    }
    None -> pages
  }
}

/// A turn that called the server and ended, and the turn after it.
fn two_turns(run: fn(Hub, String, Turn) -> Nil) -> Nil {
  use hub <- tools_support.hub(saying(content()))
  support.drain(hub.context)
  let session = support.fresh("earlier")
  let first = support.claimed(hub.context, session)
  let text = answered(hub, first, "a", "find")
  assert text == content()
  record(hub, first, "call_tool", "a", "find", text)
  finish(hub.context, first)
  run(hub, session, next(hub.context, session))
}

pub fn a_later_turn_lists_and_reads_the_whole_result_test() -> Nil {
  use hub, session, turn <- two_turns
  let listed = list_results(hub.context, turn)
  // The number of the message, then that of the event in its turn.
  let number = number_of(listed)
  assert number == 1_000_003
  assert string.contains(listed.1, "\"tool\":\"call_tool\"")
  // A window of 1_000_000 tokens still gets pages that stay whole.
  let large = Context(..hub.context, input_tokens: 1_000_000)
  assert read_all(large, turn, number, 0, 19_800, "") == content()
  let small = Context(..hub.context, input_tokens: 8192)
  assert read_all(small, turn, number, 0, 2048, "") == content()
  assert read(hub.context, turn, number + 1, 0) == unknown
  assert read(hub.context, turn, 99_000_003, 0) == unknown

  // The later turns do not carry the result itself.
  finish(hub.context, turn)
  let third = next(hub.context, session)
  let assert #(200, planned) =
    support.call(hub.context, third, third.token, "context", "c", [
      #("tools_bytes", json.int(2)),
    ])
  assert !string.contains(planned, "TAIL-MARKER-7f3a")
  assert !string.contains(planned, "line й€")
  assert number_of(list_results(hub.context, third)) == number
}

pub fn another_conversation_does_not_see_the_result_test() -> Nil {
  use hub, _, _ <- two_turns
  let same_person = support.claimed(hub.context, support.fresh("earlier-other"))
  assert list_results(hub.context, same_person) == nothing
  assert read(hub.context, same_person, 1_000_003, 0) == unknown

  let user = browser.sign_in(hub.context)
  let question = support.fresh("stranger")
  let path = "/api/v1/sessions/" <> support.fresh("strangers") <> "/messages"
  let request =
    support.post(path, "", question, [#("text", json.string(question))])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  let assert #(202, _) = support.send(hub.context, request)
  let #(key, body) = support.claim_until(hub.context, question, 1000)
  let stranger =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key: key,
    )
  assert list_results(hub.context, stranger) == nothing
  assert read(hub.context, stranger, 1_000_003, 0) == unknown
}

pub fn only_server_calls_are_seen_across_turns_test() -> Nil {
  use hub <- tools_support.hub(saying(content()))
  support.drain(hub.context)
  let session = support.fresh("earlier-shell")
  let first = support.claimed(hub.context, session)
  record(hub, first, "shell", "a", "find", answered(hub, first, "a", "find"))
  finish(hub.context, first)
  let turn = next(hub.context, session)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn an_undone_turn_is_not_seen_test() -> Nil {
  use hub, session, turn <- two_turns
  finish(hub.context, turn)
  // The last exchange first, then the one with the call.
  let undo = fn(key) {
    let path = "/api/v1/sessions/" <> session <> "/undo"
    let assert #(200, _) =
      support.post(path, support.access_token, key, [])
      |> support.send(hub.context, _)
    Nil
  }
  undo("undo-1")
  undo("undo-2")
  let later = next(hub.context, session)
  assert list_results(hub.context, later) == nothing
  assert read(hub.context, later, 1_000_003, 0) == unknown
}

pub fn a_server_switched_off_hides_its_results_test() -> Nil {
  use hub, _, turn <- two_turns
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      scope: "company",
      name: hub.server,
      to: mcp_hub.off,
      person: "local",
    )
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

/// What the model is given in a turn after one that read the server and ended
/// like this, when the server was switched off before the next message.
fn given_after(end: fn(Context, Turn) -> Nil) -> Nil {
  use hub <- tools_support.hub(saying(content()))
  let context = hub.context
  support.drain(context)
  let session = support.fresh("earlier-off")
  let first = support.claimed(context, session)
  let text = answered(hub, first, "a", "find")
  record(hub, first, "call_tool", "a", "find", text)
  end(context, first)
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      scope: "company",
      name: hub.server,
      to: mcp_hub.off,
      person: "local",
    )
  let turn = next(context, session)
  let assert #(200, planned) =
    support.call(context, turn, turn.token, "context", "c", [
      #("tools_bytes", json.int(2)),
    ])
  assert !string.contains(planned, "TAIL-MARKER-7f3a")
  assert !string.contains(planned, "line й€")
  assert list_results(context, turn) == nothing
  assert read(context, turn, 1_000_003, 0) == unknown
}

pub fn a_server_switched_off_after_a_failed_turn_gives_no_text_test() -> Nil {
  given_after(finish)
}

pub fn a_server_switched_off_after_an_answered_turn_gives_no_text_test() -> Nil {
  use context, turn <- given_after
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "f", [
      #("answer", json.string("{\"text\":\"done\"}")),
      #("private_draft", json.string("")),
    ])
  Nil
}

pub fn a_removed_tool_hides_its_results_test() -> Nil {
  use hub, _, turn <- two_turns
  tools_support.text("ask")
  |> string.replace("\"name\":\"find\"", "\"name\":\"seek\"")
  |> tools_support.publish(hub, _)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn without_servers_or_the_call_tool_nothing_earlier_is_seen_test() -> Nil {
  use hub, _, turn <- two_turns
  let off = Context(..hub.context, mcp: None)
  assert list_results(off, turn) == nothing
  assert read(off, turn, 1_000_003, 0) == unknown

  let assert Ok(grant) =
    identity.read_turn_token(
      hub.context.turn_key,
      hub.context.clock,
      token: turn.token,
    )
  let assert Ok(token) =
    identity.issue_turn_token(
      hub.context.turn_key,
      hub.context.clock,
      identity.Grant(..grant, tools: []),
      60,
    )
  let without = support.Turn(..turn, token:)
  assert list_results(hub.context, without) == nothing
  assert read(hub.context, without, 1_000_003, 0) == unknown
}

/// A turn after one whose journal `wrote` filled.
fn after(hub: Hub, wrote: fn(Turn) -> Nil, run: fn(Turn) -> Nil) -> Nil {
  support.drain(hub.context)
  let session = support.fresh("earlier-saved")
  let first = support.claimed(hub.context, session)
  wrote(first)
  finish(hub.context, first)
  run(next(hub.context, session))
}

pub fn a_result_without_its_receipt_is_not_seen_test() -> Nil {
  use hub <- tools_support.hub(saying(content()))
  let wrote = fn(turn) {
    record(hub, turn, "call_tool", "a", "find", content())
  }
  use turn <- after(hub, wrote)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn a_journal_that_differs_from_the_receipt_is_not_seen_test() -> Nil {
  use hub <- tools_support.hub(saying(content()))
  let wrote = fn(turn) {
    let text = answered(hub, turn, "a", "find")
    record(hub, turn, "call_tool", "a", "find", text <> "more")
  }
  use turn <- after(hub, wrote)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn a_replaced_route_hides_the_saved_answer_test() -> Nil {
  use hub, _, turn <- two_turns
  assert number_of(list_results(hub.context, turn)) == 1_000_003
  tools_support.move(hub)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn a_disconnected_person_does_not_see_the_saved_answer_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let hub = personal_keys_test.server_of_rights(hub)
  let user = browser.sign_in(hub.context)
  personal_keys_test.connect(hub, user, "manager")
  let wrote = fn(turn) {
    let text = answered(hub, turn, "a", "find")
    record(hub, turn, "call_tool", "a", "find", text)
  }
  use turn <- after(hub, wrote)
  assert number_of(list_results(hub.context, turn)) == 1_000_003
  personal_keys_test.disconnect(hub)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, 1_000_003, 0) == unknown
}

pub fn an_approved_call_is_read_by_its_send_receipt_test() -> Nil {
  use hub <- tools_support.hub(saying(content()))
  support.drain(hub.context)
  let #(session, first) = tools_support.allowed(hub, "a", "{}")
  let text = answered(hub, first, "a", "drop")
  assert text == content()
  record(hub, first, "call_tool", "a", "drop", text)
  finish(hub.context, first)
  let turn = next(hub.context, session)
  let number = number_of(list_results(hub.context, turn))
  assert read_all(hub.context, turn, number, 0, 19_800, "") == content()
  tools_support.move(hub)
  assert list_results(hub.context, turn) == nothing
  assert read(hub.context, turn, number, 0) == unknown
}

pub fn the_list_names_the_newest_twenty_with_short_arguments_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let given = "{\"q\":\"" <> string.repeat("x", 300) <> "\"}"
  let ids =
    list.repeat(Nil, 21)
    |> list.index_map(fn(_, index) { "c" <> int.to_string(index) })
  let wrote = fn(turn) {
    let results =
      list.map(ids, fn(id) {
        let reply = tools_support.call(hub, turn, id, "find", given)
        history.ToolResult(id, send_support.content(reply), None)
      })
    let calls =
      list.map(ids, fn(id) {
        history.ToolCall(id, "call_tool", arguments(hub, "find", given))
      })
    let messages = [
      history.User("task"),
      history.ModelReply("", "", calls),
      ..results
    ]
    events(hub.context, turn, "k", history_wire.messages(messages))
  }
  use turn <- after(hub, wrote)
  let row = {
    use number <- decode.field("result", decode.int)
    use given <- decode.field("arguments", decode.string)
    decode.success(#(number, given))
  }
  let assert #(200, body) = list_results(hub.context, turn)
  let assert Ok(rows) =
    json.parse(body, decode.at(["results"], decode.list(row)))
  // The 21 results follow the task and the reply: the oldest one is left out.
  assert list.map(rows, fn(row) { row.0 })
    == list.repeat(Nil, 20)
    |> list.index_map(fn(_, index) { 1_000_004 + index })
  assert list.all(rows, fn(row) { string.length(row.1) == 256 })
}

fn row(number: Int, arguments: String) -> Listed {
  Listed(number, history.ToolCall("a", "call_tool", arguments), 1, False)
}

/// The engine writes a line for each row into one event of the history.
pub fn earlier_rows_leave_room_for_the_current_ones_test() -> Nil {
  let earlier = [
    row(1_000_003, string.repeat("a", 256)),
    row(2_000_003, string.repeat("b", 256)),
  ]
  let small = [row(3, "{}")]
  assert earlier_results.within_event(earlier, small)
    == list.append(earlier, small)
  let large = [row(3, string.repeat("c", history.event_byte_limit - 1400))]
  assert earlier_results.within_event(earlier, large)
    == [row(2_000_003, string.repeat("b", 256)), ..large]
  let full = [row(3, string.repeat("c", history.event_byte_limit))]
  assert earlier_results.within_event(earlier, full) == full
}

/// The same through the gateway: what the server answered past the old cut of
/// 20_000 bytes is there in the next turn.
pub fn the_tail_of_a_long_answer_is_read_in_a_later_turn_test() -> Nil {
  let answer = content()
  let result =
    json.object([
      #(
        "content",
        json.preprocessed_array([
          json.object([
            #("type", json.string("text")),
            #("text", json.string(answer)),
          ]),
        ]),
      ),
    ])
    |> json.to_string
  use hub <- tools_support.hub(tools_support.Says("\"result\":" <> result))
  support.drain(hub.context)
  let session = support.fresh("earlier-gateway")
  let first = support.claimed(hub.context, session)
  let reply = tools_support.call(hub, first, "a", "find", "{}")
  record(hub, first, "call_tool", "a", "find", send_support.content(reply))
  finish(hub.context, first)
  let turn = next(hub.context, session)
  let number = number_of(list_results(hub.context, turn))
  assert read_all(hub.context, turn, number, 0, 19_800, "") == answer
}
