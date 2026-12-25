//// Decides whether the working copy fits the model and what to summarise when
//// it does not. Pure: it neither calls a model nor stores anything.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history/domain.{
  type Message, type Recorded, type ToolCall, ModelReply, System, ToolResult,
  User,
}
import history/working_copy.{type Line, Line}

/// What the model of this turn can take.
pub type Limits {
  Limits(
    /// What the model accepts, without the tools and the room for its answer.
    input_tokens: Int,
    /// A tool result longer than this is shortened in the working copy.
    result_bytes: Int,
    /// The most tokens of one image, 0 when the model sees none. Then no
    /// message of the copy names an image.
    image_tokens: Int,
  )
}

/// The next request, or the summary that has to come before it.
pub type Plan {
  Fits(messages: List(Message), tokens: Int)
  /// Summarise `source` within `summary_tokens`, record the text, at most
  /// `summary_bytes` bytes of it in the JSON message (the escapes count),
  /// through `through`, then plan again. The source names no image: the model
  /// retells what it wrote about one, and may look again.
  Summarize(
    through: Int,
    source: List(Message),
    summary_tokens: Int,
    summary_bytes: Int,
  )
  /// What must stay is larger than the limit. No request may be sent.
  /// `tokens` is the smallest context a summary could lead to, or the whole
  /// copy when no summary fits into one request or would not make it smaller.
  TooLarge(tokens: Int, limit: Int)
}

/// Share of the limit given to the summary message in the working copy.
const summary_share = 8

/// The summary text is one event, and an event holds at most a million bytes.
pub const summary_bytes_limit = 500_000

/// English text takes about four bytes per token. The model is asked for this
/// many tokens when its text may take `summary_bytes` bytes.
const summary_bytes_per_token = 4

/// A summary of this many bytes is one token: less cannot hold a summary.
const summary_floor_bytes = 4

/// Room for the instruction that asks for the summary: it is not a part of the
/// history, and the request has to fit the same limit. A sixteenth of the
/// limit, and no more than the instruction itself takes.
const instruction_share = 16

const instruction_limit = 256

const verbatim_limit = 20_000

/// Room around one serialized message: the chat template markers and the
/// envelope of the request (`model`, `max_tokens`, the separators). The bytes
/// of the message JSON are charged separately, so a token, which holds at
/// least one byte, stays within the estimate.
const message_room = 16

/// Room for the user message around an image: its role and its label.
const image_room = 96

/// Room kept in the request for the instruction that asks for the summary.
pub fn instruction_tokens(limit: Int) -> Int {
  int.min(limit / instruction_share, instruction_limit)
}

/// Whether anything could ever fit into these limits.
pub fn check(limits: Limits) -> Result(Nil, domain.Invalid) {
  // Below eight tokens neither a message nor a summary has room.
  case
    limits.input_tokens >= 8
    && limits.result_bytes > 0
    && limits.image_tokens >= 0
  {
    True -> Ok(Nil)
    False -> Error(domain.InvalidNumber)
  }
}

type Offer {
  /// The tail that stays after the summary and the part that is summarised.
  Offer(
    through: Int,
    kept: Int,
    source: Int,
    /// Bytes a summary may take in the JSON message so that the working
    /// copy fits the limit.
    room: Int,
    /// Bytes a summary may take so that the request for it fits the limit.
    request: Int,
    /// The share of the limit the summary may take at most.
    share: Int,
  )
}

/// The plan of a turn without earlier exchanges.
pub fn plan(events: List(Recorded), limits: Limits) -> Plan {
  plan_session(events, limits, None, [])
}

/// Keep the two kinds of summary independent: a session cut can never
/// contain a partial reply, a tool result or the current task. The engine
/// echoes the cut and uses it as part of its request key.
pub fn plan_session(
  events: List(Recorded),
  limits: Limits,
  summary: Option(String),
  exchanges: List(#(Int, List(String), String)),
) -> Plan {
  let limit = limits.input_tokens
  let copy = working_copy.project(events, limits.result_bytes)
  let copy = case limits.image_tokens {
    0 ->
      working_copy.WorkingCopy(
        ..copy,
        rest: list.map(copy.rest, working_copy.without_image),
      )
    _ -> copy
  }
  let tokens = tokens(_, limits.image_tokens)
  let pairs =
    list.flat_map(exchanges, fn(exchange) {
      let #(sequence, questions, answer) = exchange
      // One cut covers the opening, every correction and the checked answer.
      list.fold_right(
        questions,
        [Line(sequence, ModelReply(answer, "", []))],
        fn(lines, text) { [Line(sequence, User(text)), ..lines] },
      )
    })
  let past = case summary {
    None -> pairs
    Some(text) -> [Line(0, User(working_copy.summary_prefix <> text)), ..pairs]
  }
  let opening = tokens(copy.opening)
  let previous = tokens(past)
  let steps = tokens(copy.rest)
  let fixed = opening + previous
  let total = fixed + steps
  use <- bool.lazy_guard(total <= limit, fn() {
    use <- bool.lazy_guard(past == [], fn() {
      Fits(working_copy.messages(copy), total)
    })
    let #(rules, task) =
      list.split_while(copy.opening, fn(line) {
        case line.message {
          System(_) -> True
          User(_) | ModelReply(..) | ToolResult(..) -> False
        }
      })
    let lines = list.flatten([rules, past, task, copy.rest])
    Fits(list.map(lines, fn(line) { line.message }), total)
  })
  let local = domain.safe_cuts(events)
  let cuts = list.map(exchanges, fn(exchange) { exchange.0 })
  let smallest =
    opening
    + minimum(past, cuts, previous, tokens)
    + minimum(copy.rest, local, steps, tokens)
  use <- bool.guard(smallest > limit, TooLarge(smallest, limit))
  let none = working_copy.no_edits()
  case compact(past, cuts, opening + steps, previous, limit, tokens, none) {
    Ok(#(cut, bytes)) -> summarize(past, none, cut, 0 - cut, bytes)
    Error(NoCut) | Error(NothingFits) -> {
      use <- bool.guard(local == [], TooLarge(total, limit))
      let edits =
        working_copy.summary_edits(events, limits.result_bytes, estimate)
      case compact(copy.rest, local, fixed, steps, limit, tokens, edits) {
        Ok(#(cut, bytes)) -> summarize(copy.rest, edits, cut, cut, bytes)
        Error(NoCut) | Error(NothingFits) -> TooLarge(total, limit)
      }
    }
  }
}

fn summarize(
  lines: List(Line),
  edits: working_copy.SummaryEdits,
  cut: Int,
  through: Int,
  bytes: Int,
) -> Plan {
  Summarize(
    through:,
    source: working_copy.summary_source(lines, edits, cut),
    summary_tokens: bytes / summary_bytes_per_token,
    summary_bytes: bytes,
  )
}

fn minimum(
  lines: List(Line),
  cuts: List(Int),
  size: Int,
  tokens: fn(List(Line)) -> Int,
) -> Int {
  case list.last(cuts) {
    Error(Nil) -> size
    Ok(cut) ->
      int.min(
        size,
        estimate(User(working_copy.summary_prefix))
          + summary_floor_bytes
          + tokens(after(lines, cut)),
      )
  }
}

/// Why no part of the lines can become a summary.
type NoSummary {
  /// There is no safe place to cut.
  NoCut
  /// No summary fits into its request and makes the copy smaller.
  NothingFits
}

fn compact(
  lines: List(Line),
  cuts: List(Int),
  opening: Int,
  size: Int,
  limit: Int,
  tokens: fn(List(Line)) -> Int,
  edits: working_copy.SummaryEdits,
) -> Result(#(Int, Int), NoSummary) {
  use <- bool.guard(cuts == [], Error(NoCut))
  // The summary message is the prefix, the text of the reserved size and the
  // room around the message.
  let prefix = estimate(User(working_copy.summary_prefix))
  let share = int.min(limit / summary_share, summary_bytes_limit)
  let instruction = instruction_tokens(limit)
  let #(offers, _, _, _, _) =
    list.fold(cuts, #([], lines, 0, 0, edits), fn(state, cut) {
      let #(offers, remaining, source, asked, edits) = state
      let #(batch, remaining) =
        list.split_while(remaining, fn(line) { line.sequence <= cut })
      let source = source + tokens(batch)
      let #(extra, edits) = working_copy.advance(edits, batch, cut)
      let asked =
        list.fold(batch, asked + extra, fn(cost, line) {
          cost + estimate(line.message)
        })
      let kept = size - source
      let offer =
        Offer(
          through: cut,
          kept:,
          source:,
          room: limit - opening - prefix - kept,
          request: { limit - instruction - asked } * summary_bytes_per_token,
          share:,
        )
      #([offer, ..offers], remaining, source, asked, edits)
    })
  let offers = list.reverse(offers)
  let verbatim = int.min(limit / 4, verbatim_limit)
  // Prefer the earliest cut that leaves the tail short enough to stay as it
  // is and lets the summary fit both the request and the copy.
  case
    list.find(offers, fn(offer) {
      offer.kept <= verbatim && fits(offer) >= summary_floor_bytes
    })
  {
    Ok(offer) -> Ok(#(offer.through, fits(offer)))
    Error(Nil) ->
      // A step towards what fits: the summary must be smaller than what it
      // replaces, so every such round shrinks the copy and moves the edge
      // forward. What does not fit into one request is summarised in the next
      // round. The room for the copy is used when there is any, so the round
      // may end with a copy that fits.
      list.filter(offers, fn(offer) {
        let bytes = step(offer)
        offer.request >= summary_floor_bytes
        && bytes >= summary_floor_bytes
        && offer.source > prefix + bytes
      })
      |> list.last
      |> result.map(fn(offer) { #(offer.through, step(offer)) })
      |> result.replace_error(NothingFits)
  }
}

/// The summary the copy has room for, within the share.
fn fits(offer: Offer) -> Int {
  int.min(offer.share, int.min(offer.room, offer.request))
}

/// A summary for a step that may still leave the copy over the limit: the
/// largest the request and the share allow, or less when the copy has room.
fn step(offer: Offer) -> Int {
  case offer.room >= summary_floor_bytes {
    True -> int.min(offer.share, int.min(offer.room, offer.request))
    False -> int.min(offer.share, offer.request)
  }
}

fn after(lines: List(Line), cut: Int) -> List(Line) {
  list.drop_while(lines, fn(line) { line.sequence <= cut })
}

fn tokens(lines: List(Line), image_tokens: Int) -> Int {
  list.fold(lines, 0, fn(total, line) {
    let image = case line.message {
      ToolResult(image: Some(_), ..) -> image_tokens + image_room
      ToolResult(image: None, ..) | System(_) | User(_) | ModelReply(..) -> 0
    }
    total + estimate(line.message) + image
  })
}

/// Bytes the text takes in the JSON message, without the quotes around it.
/// The caller keeps the stored summary within `summary_bytes` by this count.
pub fn escaped_bytes(text: String) -> Int {
  let quoted = json.to_string(json.string(text))
  bit_array.byte_size(bit_array.from_string(quoted)) - 2
}

/// The most tokens a message can take. Every token holds at least one byte,
/// so the serialized JSON message is the bound; the room covers the chat
/// template and the request envelope. The same shape as in
/// `models/complete/body`. An image of the message is not in it.
pub fn estimate(message: Message) -> Int {
  let encoded = json.to_string(message_json(message))
  bit_array.byte_size(bit_array.from_string(encoded)) + message_room
}

fn message_json(message: Message) -> Json {
  case message {
    System(text) ->
      json.object([
        #("role", json.string("system")),
        #("content", json.string(text)),
      ])
    User(text) ->
      json.object([
        #("role", json.string("user")),
        #("content", json.string(text)),
      ])
    ModelReply(text:, reasoning:, tool_calls:) -> {
      let calls = [#("tool_calls", json.array(tool_calls, call_json))]
      let rest = case reasoning {
        "" -> calls
        _ -> [#("reasoning_content", json.string(reasoning)), ..calls]
      }
      json.object([
        #("role", json.string("assistant")),
        #("content", json.string(text)),
        ..rest
      ])
    }
    ToolResult(call_id:, content:, ..) ->
      json.object([
        #("role", json.string("tool")),
        #("tool_call_id", json.string(call_id)),
        #("content", json.string(content)),
      ])
  }
}

fn call_json(call: ToolCall) -> Json {
  json.object([
    #("id", json.string(call.id)),
    #("type", json.string("function")),
    #(
      "function",
      json.object([
        #("name", json.string(string.replace(call.name, ".", "_"))),
        #("arguments", json.string(call.arguments)),
      ]),
    ),
  ])
}
