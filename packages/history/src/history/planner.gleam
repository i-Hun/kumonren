//// Decides whether the working copy fits the model and what to summarise when
//// it does not. Pure: it neither calls a model nor stores anything.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import history/cut
import history/domain.{
  type Message, type Recorded, ModelReply, System, ToolResult, User,
}
import history/size
import history/verbatim
import history/weights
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
    /// The input of the model, when `input_tokens` is a smaller limit that
    /// asks for a summary early. What the person wrote is sized by this one.
    full_tokens: Int,
    /// The provider's count for the last request. What was in it is counted
    /// in its tokens; what was not sent yet stays at one token per byte.
    density: Option(size.Density),
    /// Another model's summaries have their own window and no measured prefix.
    summary_input: Option(Int),
    /// The provider refused this copy despite its estimated size.
    force: Bool,
    /// A person asked to summarise the earlier exchanges through this one.
    compact: Option(Int),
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
  /// What must stay is too large or a refused copy cannot shrink.
  /// `tokens` is the smallest context a summary could lead to, or the whole
  /// copy when no summary fits into one request or would not make it smaller.
  /// `summary_limited` means a reducing cut lacked summary request space.
  TooLarge(tokens: Int, limit: Int, summary_limited: Bool)
}

/// The summary text is one event, and an event holds at most a million bytes.
pub const summary_bytes_limit = cut.summary_bytes_limit

/// Room kept in the request for the instruction that asks for the summary.
pub fn instruction_tokens(limit: Int) -> Int {
  cut.instruction_tokens(limit)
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

/// The plan of a turn without earlier exchanges.
pub fn plan(events: List(Recorded), limits: Limits) -> Plan {
  plan_session(events, limits, None, [], [])
}

/// Keep the two kinds of summary independent: a session cut can never
/// contain a partial reply, a tool result or the current task. The engine
/// echoes the cut and uses it as part of its request key. `said` is what the
/// person wrote in the exchanges that the session summary already covers.
pub fn plan_session(
  events: List(Recorded),
  limits: Limits,
  summary: Option(String),
  said: List(String),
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
  let weight = weights.for_request(events, exchanges, limits.density)
  let opening = weights.tokens(copy.opening, limits.image_tokens, weight.turn)
  let asked = requested(limits, copy, summary, said, exchanges, weight, opening)
  use <- with_request(asked)
  let attempt = plan_copy(
    events,
    limits,
    copy,
    summary,
    said,
    exchanges,
    weight,
    opening,
    _,
  )
  // What the person wrote gives way before the turn has to end for its size.
  case attempt(verbatim.budget(limits.full_tokens, opening)) {
    // Only a real shortage at the full limit can displace retained words.
    // A provider refusal alone is not a new budget.
    TooLarge(..) if !limits.force && limit >= limits.full_tokens -> attempt(0)
    Fits(..) as plan | Summarize(..) as plan | TooLarge(..) as plan -> plan
  }
}

fn with_request(asked: Option(Plan), otherwise: fn() -> Plan) -> Plan {
  case asked {
    Some(plan) -> plan
    None -> otherwise()
  }
}

/// The summary that a person asked for. None when there is nothing to cover or
/// the summary would not be smaller than what it replaces.
fn requested(
  limits: Limits,
  copy: working_copy.WorkingCopy,
  summary: Option(String),
  said: List(String),
  exchanges: List(#(Int, List(String), String)),
  weight: weights.Weights,
  opening: Int,
) -> Option(Plan) {
  use through <- option.then(limits.compact)
  let cuts =
    list.index_map(exchanges, fn(exchange, i) { cut.Cut(i + 1, 0 - exchange.0) })
  use asked <- option.then(
    list.find(cuts, fn(c) { c.through == 0 - through })
    |> option.from_result,
  )
  let past_tokens = weights.tokens(_, limits.image_tokens, weight.past)
  let pairs = working_copy.exchanges(exchanges)
  let past = case summary {
    None -> pairs
    Some(text) -> [weights.session_summary(text), ..pairs]
  }
  let earlier =
    list.map(said, fn(text) { Line(0, User(text)) }) |> verbatim.by_person
  let questions = verbatim.by_person(pairs)
  let budget = verbatim.budget(limits.full_tokens, opening)
  let stays = fn(cut) {
    list.append(earlier, verbatim.through(questions, cut))
    |> verbatim.newest(budget)
    |> past_tokens
  }
  let steps = weights.tokens(copy.rest, limits.image_tokens, weight.turn)
  let none = working_copy.no_edits()
  cut.compact(
    past,
    [asked],
    opening + steps,
    past_tokens(past),
    room(Limits(..limits, force: True)),
    stays,
    past_tokens,
    weight.past,
    none,
  )
  |> option.from_result
  |> option.map(fn(found) { summarize(past, none, found.0, found.1) })
}

/// A summary replaces replies and results. The newest messages of the person
/// that take at most `budget` tokens stay beside it as they are.
fn plan_copy(
  events: List(Recorded),
  limits: Limits,
  copy: working_copy.WorkingCopy,
  summary: Option(String),
  said: List(String),
  exchanges: List(#(Int, List(String), String)),
  weight: weights.Weights,
  opening: Int,
  budget: Int,
) -> Plan {
  let limit = limits.input_tokens
  let past_tokens = weights.tokens(_, limits.image_tokens, weight.past)
  let turn_tokens = weights.tokens(_, limits.image_tokens, weight.turn)
  let pairs = working_copy.exchanges(exchanges)
  let earlier =
    list.map(said, fn(text) { Line(0, User(text)) }) |> verbatim.by_person
  let words = working_copy.said(events) |> verbatim.by_person
  let #(kept_earlier, kept_words) =
    verbatim.split(
      earlier,
      verbatim.through(words, domain.summarized_through(events)),
      budget,
    )
  let copy =
    working_copy.WorkingCopy(..copy, rest: list.append(kept_words, copy.rest))
  let past = case summary {
    None -> pairs
    Some(text) ->
      list.flatten([kept_earlier, [weights.session_summary(text)], pairs])
  }
  let previous = past_tokens(past)
  let steps = turn_tokens(copy.rest)
  let fixed = opening + previous
  let total = fixed + steps
  use <- bool.lazy_guard(total <= limit && !limits.force, fn() {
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
  let local = list.map(domain.safe_cuts(events), fn(id) { cut.Cut(id, id) })
  let cuts =
    list.index_map(exchanges, fn(exchange, i) { cut.Cut(i + 1, 0 - exchange.0) })
  let questions = verbatim.by_person(pairs)
  // The tokens of the messages that stay beside a summary through `cut`.
  let stays_past = fn(cut) {
    list.append(earlier, verbatim.through(questions, cut))
    |> verbatim.newest(budget)
    |> past_tokens
  }
  let stays_local = fn(cut) {
    verbatim.through(words, cut) |> verbatim.newest(budget) |> turn_tokens
  }
  let smallest = case total <= limit {
    True -> total
    False ->
      opening
      + cut.minimum(past, cuts, previous, stays_past, past_tokens)
      + cut.minimum(copy.rest, local, steps, stays_local, turn_tokens)
  }
  use <- bool.guard(smallest > limit, TooLarge(smallest, limit, False))
  let none = working_copy.no_edits()
  let session =
    cut.compact(
      past,
      cuts,
      opening + steps,
      previous,
      room(limits),
      stays_past,
      past_tokens,
      weight.past,
      none,
    )
  case session {
    Ok(#(cut, bytes)) -> summarize(past, none, cut, bytes)
    Error(reason) -> {
      let limited = reason == cut.SourceTooLarge
      use <- bool.guard(local == [], TooLarge(total, limit, limited))
      let edits =
        working_copy.summary_edits(events, limits.result_bytes, size.estimate)
      let turn =
        cut.compact(
          copy.rest,
          local,
          fixed,
          steps,
          room(limits),
          stays_local,
          turn_tokens,
          weight.turn,
          edits,
        )
      case turn {
        Ok(#(cut, bytes)) -> summarize(copy.rest, edits, cut, bytes)
        Error(reason) ->
          TooLarge(total, limit, limited || reason == cut.SourceTooLarge)
      }
    }
  }
}

fn room(limits: Limits) -> cut.Room {
  cut.Room(limits.input_tokens, limits.summary_input, limits.force)
}

fn summarize(
  lines: List(Line),
  edits: working_copy.SummaryEdits,
  cut: cut.Cut,
  bytes: Int,
) -> Plan {
  Summarize(
    through: cut.through,
    source: working_copy.summary_source(lines, edits, cut.position),
    summary_tokens: bytes / cut.summary_bytes_per_token,
    summary_bytes: bytes,
  )
}
