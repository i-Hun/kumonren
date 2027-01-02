//// A reader of `/api/v1/turns/{turn_id}/steps` that asks again with the cursor
//// of the last answer has the same list as one who reads it all anew.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/http.{Get}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import history
import hub/company_people
import hub/context.{type Context}
import hub/history_wire
import hub/key_support
import hub/openapi
import hub/openapi_calls
import hub/steps
import hub/support.{type Turn}
import sessions
import turn_calls
import turn_journals

type Answer {
  /// Of each step its number, name or kind, and outcome.
  Answer(steps: List(#(Int, String, String)), next: String, more: Bool)
}

fn decoder() -> Decoder(Answer) {
  let step = {
    use number <- decode.field("number", decode.int)
    use kind <- decode.field("kind", decode.string)
    use name <- decode.optional_field("name", kind, decode.string)
    use outcome <- decode.optional_field("outcome", "", decode.string)
    decode.success(#(number, name, outcome))
  }
  use steps <- decode.field("steps", decode.list(step))
  use next <- decode.field("next", decode.string)
  use more <- decode.field("more", decode.bool)
  decode.success(Answer(steps:, next:, more:))
}

fn read(context: Context, turn: Turn, query: String) -> Answer {
  let body =
    openapi_calls.expect(
      context,
      openapi.documented(Get, "/api/v1/turns/{turn_id}/steps"),
      200,
      openapi_calls.get("/api/v1/turns/" <> turn.id <> "/steps" <> query),
    ).1
  let assert Ok(answer) = json.parse(body, decoder())
  answer
}

fn record(
  context: Context,
  turn: Turn,
  key: String,
  messages: List(history.Message),
) -> Nil {
  let body = [#("events", history_wire.messages(messages))]
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", key, body)
  Nil
}

fn ask(context: Context, turn: Turn, key: String) -> Nil {
  let body = support.model_body(support.model)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "model-calls", key, body)
  Nil
}

pub fn a_reader_gets_only_what_is_new_or_changed_test() -> Nil {
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  use database <- support.with_database
  let context = support.hub(database, Some(provider))
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let empty = read(context, turn, "")
  assert empty.steps == [] && !empty.more

  ask(context, turn, "model-1")
  let call = fn(id, name) { history.ToolCall(id, name, "{}") }
  record(context, turn, "a", [
    history.ModelReply("", "", [call("c1", "one"), call("c2", "two")]),
    history.ToolResult("c1", "done", None),
  ])
  let first = read(context, turn, "?after=" <> empty.next)
  assert first.steps
    == [
      #(1, "model_call", "answered"),
      #(2, "one", "returned"),
      #(3, "two", "not_yet"),
    ]
  let nothing = read(context, turn, "?after=" <> first.next)
  assert nothing == Answer(..first, steps: [])

  // The result of a call that was shown, and the steps behind it.
  record(context, turn, "b", [history.ToolResult("c2", "done", None)])
  ask(context, turn, "model-2")
  record(context, turn, "c", [
    history.ModelReply("", "", [call("c1", "three")]),
  ])
  let second = read(context, turn, "?after=" <> first.next)
  assert second.steps
    == [
      #(3, "two", "returned"),
      #(4, "model_call", "answered"),
      #(5, "three", "not_yet"),
    ]
  // By the page, the same change and no step twice or never.
  let page = read(context, turn, "?limit=2&after=" <> first.next)
  assert page.more && page.steps == list.take(second.steps, 2)
  let rest = read(context, turn, "?limit=2&after=" <> page.next)
  assert !rest.more && rest.steps == list.drop(second.steps, 2)
  assert rest.next == second.next

  // The end of the turn decides what stayed open.
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  let last = read(context, turn, "?after=" <> second.next)
  assert last.steps == [#(5, "three", "none")]
  assert read(context, turn, "?after=" <> last.next).steps == []
  assert list.length(read(context, turn, "").steps) == 5
}

pub fn a_key_reads_the_steps_of_its_own_turns_only_test() -> Nil {
  use database <- support.with_database
  use _ <- company_people.with_administrator(database)
  let hub = support.hub(database, None) |> support.with_sandboxes
  let ann = company_people.someone(database, "Ann").id
  let #(key, other) = #(key_support.key(hub, ann), key_support.key(hub, ann))
  let turn = key_support.asked(hub, key, "orders")
  let path = "turns/" <> turn.id <> "/steps"
  assert key_support.read(hub, key, path).0 == 200
  assert key_support.read(hub, other, path)
    == #(404, "{\"error\":\"unknown_turn\"}")
}

/// What a reader keeps: each step in the place of its number.
fn kept(
  shown: List(steps.Numbered),
  news: List(steps.Numbered),
) -> List(steps.Numbered) {
  list.fold(news, dict.from_list(numbers(shown)), fn(found, one) {
    dict.insert(found, one.number, one)
  })
  |> dict.to_list
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
  |> list.map(fn(pair) { pair.1 })
}

fn numbers(shown: List(steps.Numbered)) -> List(#(Int, steps.Numbered)) {
  list.map(shown, fn(one) { #(one.number, one) })
}

fn read_on(
  all: List(steps.Numbered),
  after: steps.Cursor,
  shown: List(steps.Numbered),
  limit: Int,
) -> #(steps.Cursor, List(steps.Numbered)) {
  let #(page, next, more) = steps.page(all, after, limit)
  assert list.length(page) <= limit
  let shown = kept(shown, page)
  case more {
    True -> read_on(all, next, shown, limit)
    False -> #(next, shown)
  }
}

/// Many changes between two looks, each more than a page.
pub fn pages_of_changes_lose_no_step_test() -> Nil {
  let requests = list.repeat(Nil, 30) |> list.index_map(fn(_, i) { i + 1 })
  let event = fn(sequence, kind, number) {
    let id = "t/model-" <> int.to_string(number)
    turn_journals.Event(sequence, kind, id, "m", "", "")
  }
  let asked =
    list.map(requests, fn(number) { event(number, "usage.reserved", number) })
  let calls = fn(state, late) {
    use number <- list.map(requests)
    turn_calls.Call(number, number, 1, state, number + late)
  }
  let settled =
    list.map(requests, fn(number) {
      event(30 + number, "usage.settled", number)
    })
  let journal = fn(events, final: Option(Int)) {
    turn_journals.Journal(events:, final:)
  }
  let begun = list.take(calls(turn_calls.Unmarked, 0), 9)
  let states = [
    steps.all(journal(list.take(asked, 10), None), begun),
    steps.all(journal(asked, None), calls(turn_calls.Started, 40)),
    steps.all(
      journal(list.append(asked, settled), None),
      calls(turn_calls.Returned, 80),
    ),
    steps.all(
      journal(list.append(asked, settled), Some(70)),
      calls(turn_calls.Started, 40),
    ),
  ]
  use limit <- list.each([1, 7, 200])
  list.fold(states, #(steps.start, []), fn(reader, all) {
    let #(next, shown) = read_on(all, reader.0, reader.1, limit)
    assert shown == all
    assert steps.parse_cursor(steps.cursor_text(next)) == Some(next)
    #(next, shown)
  })
}

pub fn a_broken_cursor_is_refused_test() -> Nil {
  use text <- list.each(["", "1", "1.2", "1.2.x", "-1.2.3", "1.2.3.4"])
  assert steps.parse_cursor(text) == None
}
