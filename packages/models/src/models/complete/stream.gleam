//// A streamed reply of an OpenAI-compatible provider: from its bytes, cut
//// anywhere, to one complete reply, and which of its text to show on the way.
//// Pure: the caller brings the bytes and the time.

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/reply.{type Reply, Reply}
import models/domain
import models/input

/// The first text is shown at once, more of it not more often than this.
const show_every_ms = 500

/// What has arrived of one reply, and what of it was shown.
pub opaque type Stream {
  Stream(
    /// The model that was asked. The text of another one is never shown.
    route: String,
    byte_limit: Int,
    /// The bytes after the last line end, the newest piece first.
    line: List(BitArray),
    line_bytes: Int,
    /// The first model that the reply names.
    model: String,
    /// The newest piece first.
    content: List(String),
    reasoning: List(String),
    calls: Dict(Int, Call),
    /// Bytes of the content, reasoning and arguments.
    bytes: Int,
    usage: Option(reply.Usage),
    choice: ChoiceState,
    finish: reply.Finish,
    failure: Option(domain.Failure),
    /// Text that nobody saw yet, the newest piece first.
    hidden: List(String),
    shown_ms: Option(Int),
  )
}

type ChoiceState {
  NoChoiceYet
  ChoiceCame
  ContextRefused
}

/// What ends a line.
type LineEnd {
  LineBreak
  EndOfStream
}

type Call {
  Call(id: String, name: String, arguments: List(String))
}

/// `route` is the model that was asked; a reply may take `byte_limit` bytes at
/// most.
pub fn new(route: String, byte_limit: Int) -> Stream {
  Stream(
    route:,
    byte_limit:,
    line: [],
    line_bytes: 0,
    model: "",
    content: [],
    reasoning: [],
    calls: dict.new(),
    bytes: 0,
    usage: None,
    choice: NoChoiceYet,
    finish: reply.Pending,
    failure: None,
    hidden: [],
    shown_ms: None,
  )
}

/// Takes the next bytes. The text is what to show now, often nothing.
pub fn push(
  stream: Stream,
  bytes: BitArray,
  now_ms now_ms: Int,
) -> #(Stream, String) {
  let stream = read_lines(stream, bytes)
  let due = case stream.shown_ms {
    None -> True
    Some(at) -> now_ms - at >= show_every_ms
  }
  case due, visible(stream) {
    False, _ | True, "" -> #(stream, "")
    True, text -> #(Stream(..stream, hidden: [], shown_ms: Some(now_ms)), text)
  }
}

/// The complete reply and the text that is still to show. A closed connection
/// looks like the end of a reply, so the reply must have said that it ended.
pub fn finish(stream: Stream) -> Result(#(Reply, String), domain.Failure) {
  let stream = end_line(stream, at: EndOfStream)
  let invalid = domain.Lost("invalid_reply")
  use Nil <- result.try(case stream.failure, stream.choice == ContextRefused {
    Some(failure), _ -> Error(failure)
    None, True -> Error(domain.ContextOverflow)
    None, False -> Ok(Nil)
  })
  use <- bool.guard(
    stream.finish == reply.Pending,
    Error(domain.Lost("connection")),
  )
  use <- bool.guard(
    stream.choice == NoChoiceYet || stream.model == "",
    Error(invalid),
  )
  use calls <- result.map(
    dict.to_list(stream.calls)
    |> list.sort(fn(left, right) { int.compare(left.0, right.0) })
    |> list.try_map(fn(entry) { complete_call(entry.1) })
    |> result.replace_error(invalid),
  )
  let reply.Usage(input_tokens:, output_tokens:, cache:) =
    option.unwrap(stream.usage, reply.no_usage)
  let content = joined(stream.content)
  #(
    Reply(
      model: stream.model,
      content:,
      reasoning: joined(stream.reasoning),
      calls:,
      finish: stream.finish,
      input_tokens:,
      output_tokens:,
      cache:,
    ),
    visible(stream),
  )
}

type IncompleteCall {
  WithoutId
  WithoutName
}

fn complete_call(call: Call) -> Result(input.ToolCall, IncompleteCall) {
  case call {
    Call(id: "", ..) -> Error(WithoutId)
    Call(name: "", ..) -> Error(WithoutName)
    Call(id:, name:, arguments:) ->
      Ok(input.ToolCall(id:, name:, arguments: joined(arguments)))
  }
}

fn visible(stream: Stream) -> String {
  let trusted = stream.model == stream.route
  case trusted && stream.failure == None {
    True -> joined(stream.hidden)
    False -> ""
  }
}

fn joined(pieces: List(String)) -> String {
  pieces |> list.reverse |> string.concat
}

/// A failed stream reads no further.
fn read_lines(stream: Stream, bytes: BitArray) -> Stream {
  use <- bool.guard(stream.failure != None, stream)
  case split_line(bytes) {
    Some(#(head, rest)) ->
      keep(stream, head) |> end_line(at: LineBreak) |> read_lines(rest)
    None -> keep(stream, bytes)
  }
}

/// The bytes before the first line end and those after it, if one came.
fn split_line(bytes: BitArray) -> Option(#(BitArray, BitArray)) {
  use at <- option.then(line_end(bytes, 0))
  case bytes {
    <<head:bytes-size(at), "\n":utf8, rest:bytes>> -> Some(#(head, rest))
    _ -> None
  }
}

fn line_end(bytes: BitArray, at: Int) -> Option(Int) {
  case bytes {
    <<"\n":utf8, _:bytes>> -> Some(at)
    <<_, rest:bytes>> -> line_end(rest, at + 1)
    _ -> None
  }
}

/// A line longer than a whole reply may be is refused: it might never end.
fn keep(stream: Stream, bytes: BitArray) -> Stream {
  let line_bytes = stream.line_bytes + bit_array.byte_size(bytes)
  case line_bytes > stream.byte_limit {
    True -> fail(stream, "reply_too_large")
    False -> Stream(..stream, line: [bytes, ..stream.line], line_bytes:)
  }
}

/// Everything but data is skipped: comments, empty lines and other fields.
fn end_line(stream: Stream, at end: LineEnd) -> Stream {
  let line = stream.line |> list.reverse |> bit_array.concat
  let stream = Stream(..stream, line: [], line_bytes: 0)
  case line {
    <<"data:":utf8, payload:bytes>> -> read_data(stream, payload, end)
    _ -> stream
  }
}

fn read_data(stream: Stream, payload: BitArray, end: LineEnd) -> Stream {
  // The connection broke inside this line, so it is no malformed chunk.
  let cut_off =
    end == EndOfStream
    && stream.finish == reply.Pending
    && stream.choice != ContextRefused
  case bit_array.to_string(payload) |> result.map(string.trim) {
    Ok("") -> stream
    Ok("[DONE]") ->
      Stream(..stream, finish: later(stream.finish, reply.Stopped))
    Ok(text) ->
      case json.parse(from: text, using: chunk_decoder()) {
        Ok(chunk) -> add(stream, chunk)
        Error(json.UnexpectedEndOfInput)
          if cut_off || end == EndOfStream && stream.choice == ChoiceCame
        -> stream
        Error(_) -> fail(stream, "invalid_reply")
      }
    Error(Nil) if cut_off -> stream
    Error(Nil) -> fail(stream, "invalid_reply")
  }
}

fn fail(stream: Stream, code: String) -> Stream {
  Stream(..stream, failure: Some(domain.Lost(code)))
}

fn add(stream: Stream, chunk: Chunk) -> Stream {
  use <- bool.lazy_guard(
    stream.choice == ContextRefused
      || {
      stream.model != "" && chunk.model != "" && stream.model != chunk.model
    },
    fn() { fail(stream, "invalid_reply") },
  )
  let named = case stream.model {
    "" -> chunk.model
    model -> model
  }
  let stream =
    Stream(..stream, model: named, usage: option.or(chunk.usage, stream.usage))
  case chunk.report {
    Some(failure) ->
      case
        failure == domain.ContextOverflow
        && stream.choice == NoChoiceYet
        && stream.usage == None
        && stream.finish == reply.Pending
      {
        True -> Stream(..stream, choice: ContextRefused)
        False -> fail(stream, "invalid_reply")
      }
    None ->
      case chunk.choices {
        [] -> stream
        [Choice(index: 0, ..) as choice] -> choose(stream, choice)
        _ -> fail(stream, "invalid_reply")
      }
  }
}

fn choose(stream: Stream, choice: Choice) -> Stream {
  let size = fn(text) { bit_array.byte_size(<<text:utf8>>) }
  let bytes =
    list.fold(
      choice.pieces,
      size(choice.content) + size(choice.reasoning),
      fn(total, piece) { total + size(piece.arguments) },
    )
  let stream =
    Stream(
      ..stream,
      choice: ChoiceCame,
      finish: later(stream.finish, choice.finish),
      bytes: stream.bytes + bytes,
      calls: list.fold(choice.pieces, stream.calls, add_piece),
      content: [choice.content, ..stream.content],
      reasoning: [choice.reasoning, ..stream.reasoning],
      hidden: [choice.content, ..stream.hidden],
    )
  case stream.bytes > stream.byte_limit {
    True -> fail(stream, "reply_too_large")
    False -> stream
  }
}

/// What the reply has said of its end after one more word about it. A reply that
/// was cut stays so.
fn later(before: reply.Finish, now: reply.Finish) -> reply.Finish {
  case before {
    reply.Pending -> now
    reply.Cut -> reply.Cut
    reply.Stopped ->
      case now {
        reply.Cut -> reply.Cut
        reply.Pending | reply.Stopped -> reply.Stopped
      }
  }
}

fn add_piece(calls: Dict(Int, Call), piece: Piece) -> Dict(Int, Call) {
  use known <- dict.upsert(calls, piece.index)
  let Call(id:, name:, arguments:) = option.unwrap(known, Call("", "", []))
  let first = fn(old, new) {
    case old {
      "" -> new
      _ -> old
    }
  }
  Call(first(id, piece.id), first(name, piece.name), [
    piece.arguments,
    ..arguments
  ])
}

type Chunk {
  Chunk(
    model: String,
    choices: List(Choice),
    usage: Option(reply.Usage),
    report: Option(domain.Failure),
  )
}

type Choice {
  Choice(
    index: Int,
    content: String,
    reasoning: String,
    pieces: List(Piece),
    finish: reply.Finish,
  )
}

/// A piece of a tool call.
type Piece {
  Piece(index: Int, id: String, name: String, arguments: String)
}

fn chunk_decoder() -> Decoder(Chunk) {
  use model <- maybe("model", "", decode.string)
  use choices <- maybe("choices", [], decode.list(choice_decoder()))
  use usage <- maybe("usage", None, decode.map(reply.usage_decoder(), Some))
  use report <- decode.then(reply.report())
  decode.success(Chunk(model:, choices:, usage:, report:))
}

fn choice_decoder() -> Decoder(Choice) {
  let nothing = #("", "", [])
  use index <- maybe("index", 0, decode.int)
  use #(content, reasoning, pieces) <- maybe("delta", nothing, delta_decoder())
  use finish <- reply.finish_reason()
  decode.success(Choice(index:, content:, reasoning:, pieces:, finish:))
}

fn delta_decoder() -> Decoder(#(String, String, List(Piece))) {
  use content <- maybe("content", "", decode.string)
  use reasoning <- maybe("reasoning_content", "", decode.string)
  use pieces <- maybe("tool_calls", [], decode.list(piece_decoder()))
  decode.success(#(content, reasoning, pieces))
}

fn piece_decoder() -> Decoder(Piece) {
  use index <- decode.field("index", decode.int)
  use id <- maybe("id", "", decode.string)
  use #(name, arguments) <- maybe("function", #("", ""), {
    use name <- maybe("name", "", decode.string)
    use arguments <- maybe("arguments", "", decode.string)
    decode.success(#(name, arguments))
  })
  decode.success(Piece(index:, id:, name:, arguments:))
}

/// A field that may be absent or null.
fn maybe(
  name: String,
  absent: a,
  decoder: Decoder(a),
  next: fn(a) -> Decoder(b),
) -> Decoder(b) {
  use found <- decode.optional_field(name, None, decode.optional(decoder))
  next(option.unwrap(found, absent))
}
