//// Decides whether the working copy fits the model and what to summarise when
//// it does not. Pure: it neither calls a model nor stores anything.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import history/domain.{type Message, type Recorded}
import history/working_copy.{type Line}

pub type Limits {
  Limits(
    /// What the model accepts, without the tools and the room for its answer.
    input_tokens: Int,
    /// A longer tool result is shortened in the working copy.
    result_bytes: Int,
  )
}

pub type Plan {
  Fits(messages: List(Message), tokens: Int)
  /// Summarise `source` within `summary_tokens`, record the summary through
  /// `through`, then plan again.
  Summarize(through: Int, source: List(Message), summary_tokens: Int)
  /// What must stay is larger than the limit. No request may be sent.
  TooLarge(tokens: Int, limit: Int)
}

const verbatim_tokens_limit = 20_000

pub fn check(limits: Limits) -> Result(Nil, domain.Invalid) {
  // Below eight tokens a summary would have no room at all.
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
  let summary_tokens = limit / 8
  let fixed = tokens(copy.opening) + summary_tokens
  let cuts = domain.safe_cuts(events)
  let smallest =
    list.last(cuts)
    |> result.map(fn(cut) { fixed + tokens(after(copy.rest, cut)) })
    |> result.unwrap(total)
  // Checked first: a summary that cannot help must not be paid for.
  use <- bool.guard(smallest > limit, TooLarge(smallest, limit))
  // The summary request itself has the same limit. What does not fit into one
  // request is summarised in the next round.
  let affordable =
    list.filter(cuts, fn(cut) {
      tokens(up_to(copy.rest, cut)) <= limit - summary_tokens
    })
  let verbatim = int.min(limit / 4, verbatim_tokens_limit)
  let chosen =
    list.find(affordable, fn(cut) {
      let kept = tokens(after(copy.rest, cut))
      kept <= verbatim && fixed + kept <= limit
    })
    |> result.lazy_or(fn() { list.last(affordable) })
  case chosen {
    Ok(through) ->
      Summarize(
        through:,
        source: list.map(up_to(copy.rest, through), fn(line) { line.message }),
        summary_tokens:,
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

/// Rather too many than too few: English and JSON have three to four bytes per
/// token, Russian more. The constant covers the role and the separators.
pub fn estimate(message: Message) -> Int {
  domain.message_bytes(message) / 3 + 8
}
