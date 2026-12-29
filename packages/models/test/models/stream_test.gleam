//// The streamed reply of a provider: how its bytes become one reply and which
//// text a watching person sees on the way. No network, no clock.

import gleam/bit_array
import gleam/json
import gleam/list
import gleam/string
import models/complete/reply.{type Reply, Reply}
import models/complete/stream
import models/domain
import models/input

const route = "model-a"

const limit = 1000

/// The reply, or the failure, and every text that was shown in order.
type Read {
  Read(outcome: Result(Reply, domain.Failure), shown: List(String))
}

/// Reads the pieces, each at its own time.
fn read(pieces: List(#(Int, BitArray))) -> Read {
  let #(state, shown) =
    list.fold(pieces, #(stream.new(route, limit), []), fn(read, piece) {
      let #(state, text) = stream.push(read.0, piece.1, now_ms: piece.0)
      #(state, seen(read.1, text))
    })
  case stream.finish(state) {
    Ok(#(reply, rest)) -> Read(Ok(reply), list.reverse(seen(shown, rest)))
    Error(failure) -> Read(Error(failure), list.reverse(shown))
  }
}

fn seen(shown: List(String), text: String) -> List(String) {
  case text {
    "" -> shown
    _ -> [text, ..shown]
  }
}

fn read_text(source: String) -> Read {
  read([#(0, <<source:utf8>>)])
}

fn data(payload: String) -> String {
  "data: " <> payload <> "\n\n"
}

fn chunk(model: String, choices: String, rest: String) -> String {
  data(
    "{\"model\":\""
    <> model
    <> "\",\"choices\":["
    <> choices
    <> "]"
    <> rest
    <> "}",
  )
}

fn said(text: String) -> String {
  let content = json.to_string(json.string(text))
  chunk(route, "{\"index\":0,\"delta\":{\"content\":" <> content <> "}}", "")
}

fn called(calls: String) -> String {
  chunk(
    route,
    "{\"index\":0,\"delta\":{\"content\":null,\"tool_calls\":["
      <> calls
      <> "]}}",
    "",
  )
}

fn finished(reason: String) -> String {
  chunk(
    route,
    "{\"index\":0,\"delta\":{},\"finish_reason\":\"" <> reason <> "\"}",
    "",
  )
}

const usage = ",\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}"

const done = "data: [DONE]\n\n"

const invalid = Error(domain.Lost("invalid_reply"))

const broken_off = Error(domain.Lost("connection"))

pub fn a_reply_cut_at_any_byte_is_the_same_test() -> Nil {
  let source =
    ": keep-alive\r\n\r\nevent: message\r\nid: 1\r\n"
    <> chunk(
      route,
      "{\"delta\":{\"role\":\"assistant\",\"reasoning_content\":\"private\",\"content\":\"\"}}",
      "",
    )
    <> said("Привет, ")
    <> string.replace(said("мир 😀"), "\n", "\r\n")
    <> finished("stop")
    <> chunk(route, "", usage)
    <> done
  let expected =
    Ok(Reply(
      route,
      "Привет, мир 😀",
      "private",
      [],
      reply.Stopped,
      5,
      7,
      domain.no_cache,
    ))
  let bytes = <<source:utf8>>
  let size = bit_array.byte_size(bytes)
  list.each(list.repeat(Nil, size) |> list.index_map(fn(_, at) { at }), fn(at) {
    let assert Ok(head) = bit_array.slice(bytes, 0, at)
    let assert Ok(tail) = bit_array.slice(bytes, at, size - at)
    let Read(outcome:, shown:) = read([#(0, head), #(0, tail)])
    assert outcome == expected
    assert string.concat(shown) == "Привет, мир 😀"
  })
  // One byte at a time, a millisecond each.
  let Read(outcome:, shown:) = read(single_bytes(bytes, 0))
  assert outcome == expected
  assert string.concat(shown) == "Привет, мир 😀"
}

fn single_bytes(bytes: BitArray, at: Int) -> List(#(Int, BitArray)) {
  case bytes {
    <<byte, rest:bytes>> -> [#(at, <<byte>>), ..single_bytes(rest, at + 1)]
    _ -> []
  }
}

pub fn calls_are_put_together_by_their_index_test() -> Nil {
  let source =
    called(
      "{\"index\":1,\"id\":\"c2\",\"function\":{\"name\":\"bash\",\"arguments\":\"\"}}",
    )
    <> called(
      "{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"read\",\"arguments\":\"{\\\"a\\\"\"}}",
    )
    <> called(
      "{\"index\":0,\"id\":\"\",\"function\":{\"name\":null,\"arguments\":\":1}\"}},{\"index\":1,\"function\":{\"arguments\":\"{}\"}}",
    )
    <> finished("tool_calls")
  let assert Read(Ok(reply), []) = read_text(source)
  assert reply.content == ""
  assert reply.calls
    == [
      input.ToolCall("c1", "read", "{\"a\":1}"),
      input.ToolCall("c2", "bash", "{}"),
    ]
}

pub fn a_call_without_an_id_or_a_name_is_no_reply_test() -> Nil {
  use call <- list.each([
    "{\"index\":0,\"function\":{\"name\":\"read\",\"arguments\":\"{}\"}}",
    "{\"index\":0,\"id\":\"c1\",\"function\":{\"arguments\":\"{}\"}}",
  ])
  assert read_text(called(call) <> finished("tool_calls")).outcome == invalid
}

pub fn usage_may_come_in_any_chunk_or_not_at_all_test() -> Nil {
  let null = chunk(route, "", ",\"usage\":null")
  let assert Read(Ok(reply), _) =
    read_text(chunk(route, "", usage) <> said("a") <> null <> done)
  assert #(reply.input_tokens, reply.output_tokens) == #(5, 7)
  let assert Read(Ok(reply), _) = read_text(said("a") <> null <> done)
  assert #(reply.input_tokens, reply.output_tokens) == #(0, 0)
}

pub fn either_mark_ends_a_reply_test() -> Nil {
  let expected =
    Ok(Reply(route, "a", "", [], reply.Stopped, 0, 0, domain.no_cache))
  assert read_text(said("a") <> finished("length")).outcome
    == Ok(Reply(route, "a", "", [], reply.Cut, 0, 0, domain.no_cache))
  assert read_text(said("a") <> done).outcome == expected
  assert read_text(said("a") <> "data: [DONE]").outcome == expected
  // What was cut off after the mark is not a part of the text.
  assert read_text(said("a") <> finished("stop") <> "data: {\"mod").outcome
    == expected
}

/// A closed connection looks like the end, so the text must say that it ended.
/// The rest that nobody saw yet stays hidden.
pub fn a_reply_that_broke_off_is_lost_test() -> Nil {
  assert read_text("") == Read(broken_off, [])
  assert read_text(done) == Read(invalid, [])
  // Cut inside a line, which may be inside a character.
  assert read_text(said("a") <> "data: {\"mod") == Read(broken_off, ["a"])
  assert read([#(0, <<said("a"):utf8, "data: ":utf8, 208>>)]).outcome
    == broken_off
  let Read(outcome:, shown:) =
    read([#(0, <<said("a"):utf8>>), #(1, <<said("b"):utf8>>)])
  assert outcome == broken_off
  assert shown == ["a"]
}

pub fn a_broken_chunk_loses_the_reply_test() -> Nil {
  use bad <- list.each([
    data("not json"),
    data("{\"error\":{\"message\":\"overloaded\"}}"),
    chunk(route, "{\"delta\":{}},{\"delta\":{}}", ""),
    chunk(route, "{\"index\":1,\"delta\":{\"content\":\"x\"}}", ""),
    chunk(route, "{\"index\":0,\"delta\":{\"content\":5}}", ""),
  ])
  let Read(outcome:, shown:) =
    read([
      #(0, <<said("a"):utf8>>),
      #(600, <<bad:utf8>>),
      #(1200, <<said("b"):utf8, finished("stop"):utf8, done:utf8>>),
    ])
  assert outcome == invalid
  assert shown == ["a"]
}

pub fn only_an_unanswered_stream_can_report_context_overflow_test() -> Nil {
  let error =
    "\"error\":{\"code\":\"context_length_exceeded\",\"message\":\"private\"}"
  let refusal = data("{" <> error <> "}")
  assert read_text(refusal <> done) == Read(Error(domain.ContextOverflow), [])
  assert read_text(data(
      "{\"choices\":[],\"error\":{\"type\":\"context_window_exceeded\"}}",
    ))
    == Read(Error(domain.ContextOverflow), [])
  let partial = said("half")
  assert read([#(0, <<partial:utf8>>), #(1, <<refusal:utf8>>)])
    == Read(invalid, ["half"])
  use ambiguous <- list.each([
    finished("stop") <> refusal,
    chunk(route, "", usage) <> refusal,
    chunk(route, "", ",\"usage\":{\"prompt_tokens\":0,\"completion_tokens\":0}")
      <> refusal,
    chunk(route, "{\"delta\":{}}", "," <> error),
    data("{" <> error <> ",\"output\":[{}]}"),
    refusal <> partial,
    data("{\"error\":{\"message\":\"context_length_exceeded\"}}"),
  ])
  assert read_text(ambiguous) == Read(invalid, [])
}

pub fn an_absent_error_is_no_error_test() -> Nil {
  let source = said("a") <> chunk(route, "", ",\"error\":null") <> done
  assert read_text(source).outcome
    == Ok(Reply(route, "a", "", [], reply.Stopped, 0, 0, domain.no_cache))
}

pub fn content_reasoning_and_arguments_count_against_the_limit_test() -> Nil {
  let half = string.repeat("a", limit / 2)
  let arguments =
    called(
      "{\"index\":0,\"id\":\"c\",\"function\":{\"name\":\"n\",\"arguments\":\""
      <> half
      <> "\"}}",
    )
  let noise = string.repeat(": a comment\n", limit)
  assert read_text(noise <> said(half) <> arguments <> done).outcome
    == Ok(Reply(
      route,
      half,
      "",
      [input.ToolCall("c", "n", half)],
      reply.Stopped,
      0,
      0,
      domain.no_cache,
    ))
  assert read_text(said(half) <> arguments <> said("a") <> done).outcome
    == Error(domain.Lost("reply_too_large"))
}

/// A line without an end would otherwise fill the memory.
pub fn an_endless_line_is_not_kept_test() -> Nil {
  let piece = string.repeat("a", limit)
  assert read([
      #(0, <<"data: ":utf8>>),
      #(0, <<piece:utf8>>),
      #(0, <<"a":utf8>>),
    ]).outcome
    == Error(domain.Lost("reply_too_large"))
}

pub fn the_text_of_another_model_is_not_shown_test() -> Nil {
  let other =
    chunk("model-b", "{\"delta\":{\"content\":\"secret\"}}", "") <> done
  let assert Read(Ok(reply), []) = read_text(other)
  assert reply.model == "model-b"
  assert reply.content == "secret"
}

pub fn the_model_is_the_first_one_named_test() -> Nil {
  let unnamed = data("{\"choices\":[{\"delta\":{\"content\":\"a\"}}]}")
  let empty = chunk("", "{\"delta\":{\"content\":\"b\"}}", "")
  let assert Read(Ok(reply), shown) =
    read([
      #(0, <<unnamed:utf8, empty:utf8>>),
      #(1, <<said("c"):utf8, done:utf8>>),
    ])
  assert reply.model == route
  // Nothing is shown before the model is known.
  assert shown == ["abc"]
  assert read_text(unnamed <> done).outcome == invalid
}

pub fn a_complete_last_chunk_is_checked_even_without_a_newline_test() -> Nil {
  let prefix = said("a") <> finished("stop")
  use tail <- list.each([
    "data: {\"model\":\"model-b\",\"choices\":[]}",
    "data: {\"error\":{}}",
    "data: {\"choices\":5}",
  ])
  assert read_text(prefix <> tail).outcome == invalid
}

pub fn a_model_that_changes_is_shown_no_further_test() -> Nil {
  let other = chunk("model-b", "{\"delta\":{\"content\":\"b\"}}", "")
  let Read(outcome:, shown:) =
    read([
      #(0, <<said("a"):utf8>>),
      #(600, <<other:utf8>>),
      #(1200, <<said("c"):utf8, done:utf8>>),
    ])
  assert shown == ["a"]
  assert outcome == invalid
}

pub fn text_is_shown_at_once_and_then_twice_a_second_test() -> Nil {
  let at = fn(ms, text) { #(ms, <<said(text):utf8>>) }
  let Read(shown:, ..) =
    read([
      at(100, "a"),
      at(200, "b"),
      at(599, "c"),
      at(600, "d"),
      at(1099, "e"),
      at(5000, "f"),
      at(5001, "g"),
      #(5002, <<done:utf8>>),
    ])
  assert shown == ["a", "bcd", "ef", "g"]
}
