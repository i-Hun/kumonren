//// Decides whether the working copy fits the model and what to summarise when
//// it does not. Pure: it neither calls a model nor stores anything.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import history/domain.{type Message, type Recorded, User}
import history/working_copy.{type Line}

pub type Limits {
  Limits(
    /// What the model accepts, without the tools and the room for its answer.
    input_tokens: Int,
    /// A tool result longer than this is shortened in the working copy.
    result_bytes: Int,
  )
}

pub type Plan {
  Fits(messages: List(Message), tokens: Int)
  /// Summarise `source` within `summary_tokens`, record the text, at most
  /// `summary_bytes` bytes of it, through `through`, then plan again.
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
const summary_bytes_limit = 500_000

/// English text takes about four bytes per token. The model is asked for this
/// many tokens when its text may take `summary_bytes` bytes.
const summary_bytes_per_token = 4

/// Room for the instruction that asks for the summary: it is not a part of the
/// history, and the request has to fit the same limit. A sixteenth of the
/// limit, and no more than the instruction itself takes.
const instruction_share = 16

const instruction_limit = 256

const verbatim_limit = 20_000

const message_room = 8

/// Room kept in the request for the instruction that asks for the summary.
pub fn instruction_tokens(limit: Int) -> Int {
  int.min(limit / instruction_share, instruction_limit)
}

pub fn check(limits: Limits) -> Result(Nil, domain.Invalid) {
  // Below eight tokens neither a message nor a summary has room.
  case limits.input_tokens >= 8 && limits.result_bytes > 0 {
    True -> Ok(Nil)
    False -> Error(domain.InvalidNumber)
  }
}

pub fn plan(events: List(Recorded), limits: Limits) -> Plan {
  let limit = limits.input_tokens
  let copy = working_copy.project(events, limits.result_bytes)
  let total = tokens(copy.opening) + tokens(copy.rest)
  use <- bool.lazy_guard(total <= limit, fn() {
    Fits(working_copy.messages(copy), total)
  })
  let summary_bytes = int.min(limit / summary_share, summary_bytes_limit)
  let summary_tokens = summary_bytes / summary_bytes_per_token
  // The summary message is the prefix, the text of the reserved size and the
  // room around the message. Nothing smaller can hold a summary.
  let summary_room = estimate(User(working_copy.summary_prefix)) + summary_bytes
  let fixed = tokens(copy.opening) + summary_room
  let cuts = domain.safe_cuts(events)
  let smallest =
    list.last(cuts)
    |> result.map(fn(cut) { fixed + tokens(after(copy.rest, cut)) })
    |> result.unwrap(total)
  // Checked first: a summary that cannot help must not be paid for.
  use <- bool.guard(smallest > limit, TooLarge(smallest, limit))
  // The request for the summary has the same limit: its source, the
  // instruction and the room for the summary text itself.
  let budget = limit - summary_tokens - instruction_tokens(limit)
  let affordable =
    list.filter(cuts, fn(cut) { tokens(up_to(copy.rest, cut)) <= budget })
  let verbatim = int.min(limit / 4, verbatim_limit)
  let chosen = case
    list.find(affordable, fn(cut) {
      let kept = tokens(after(copy.rest, cut))
      kept <= verbatim && fixed + kept <= limit
    })
  {
    Ok(through) -> Ok(through)
    Error(Nil) ->
      // A step towards what fits: the summary of the reserved size must be
      // smaller than what it replaces, so every such round shrinks the copy
      // and moves the edge forward. What does not fit into one request is
      // summarised in the next round.
      list.filter(affordable, fn(cut) {
        tokens(up_to(copy.rest, cut)) > summary_room
      })
      |> list.last
  }
  case chosen {
    Ok(through) ->
      Summarize(
        through:,
        source: list.map(up_to(copy.rest, through), fn(line) { line.message }),
        summary_tokens:,
        summary_bytes:,
      )
    Error(Nil) -> TooLarge(total, limit)
  }
}

fn up_to(lines: List(Line), cut: Int) -> List(Line) {
  list.take_while(lines, fn(line) { line.sequence <= cut })
}

fn after(lines: List(Line), cut: Int) -> List(Line) {
  list.drop_while(lines, fn(line) { line.sequence <= cut })
}

fn tokens(lines: List(Line)) -> Int {
  list.fold(lines, 0, fn(total, line) { total + estimate(line.message) })
}

/// The most tokens a message can take. Every token holds at least one byte,
/// so the bytes of the texts are the bound; the constant covers the role and
/// the separators that the chat template adds. The same rule as
/// `models.maximum_micro`.
pub fn estimate(message: Message) -> Int {
  domain.message_bytes(message) + message_room
}
