//// Where a summary can end, and whether it makes the working copy smaller.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import history/domain.{User}
import history/size
import history/working_copy.{type Line}

/// The limits that a summary has to respect.
pub type Room {
  Room(input_tokens: Int, summary_input: Option(Int), force: Bool)
}

/// Share of the limit given to the summary message in the working copy.
const summary_share = 8

/// The summary text is one event, and an event holds at most a million bytes.
pub const summary_bytes_limit = 500_000

/// English text takes about four bytes per token. The model is asked for this
/// many tokens when its text may take `summary_bytes` bytes.
pub const summary_bytes_per_token = 4

/// A summary of this many bytes is one token: less cannot hold a summary.
const summary_floor_bytes = 4

/// Prefer a cut with room for at least a short paragraph, leaving later
/// cuts available for another refusal. A smaller summary can still help.
const forced_target_bytes = 256

/// Room for the instruction that asks for the summary: it is not a part of the
/// history, and the request has to fit the same limit. A sixteenth of the
/// limit, and no more than the instruction itself takes.
const instruction_share = 16

const instruction_limit = 320

const tail_limit = 20_000

/// Room kept in the request for the instruction that asks for the summary.
pub fn instruction_tokens(limit: Int) -> Int {
  int.min(limit / instruction_share, instruction_limit)
}

/// Compare positions in the copy, but report the signed id in the request key.
pub type Cut {
  Cut(position: Int, through: Int)
}

pub fn minimum(
  lines: List(Line),
  cuts: List(Cut),
  size: Int,
  stays: fn(Int) -> Int,
  tokens: fn(List(Line)) -> Int,
) -> Int {
  case list.last(cuts) {
    Error(Nil) -> size
    Ok(Cut(cut, _)) ->
      int.min(
        size,
        size.estimate(User(working_copy.summary_prefix))
          + summary_floor_bytes
          + stays(cut)
          + tokens(after(lines, cut)),
      )
  }
}

/// Why no part of the lines can become a summary.
pub type NoSummary {
  /// No safe cut makes the working copy smaller.
  NoReduction
  /// A reducing cut needs more room for the source and instruction.
  SourceTooLarge
}

pub fn compact(
  lines: List(Line),
  cuts: List(Cut),
  opening: Int,
  size: Int,
  bounds: Room,
  stays: fn(Int) -> Int,
  tokens: fn(List(Line)) -> Int,
  weight: fn(Line) -> Int,
  edits: working_copy.SummaryEdits,
) -> Result(#(Cut, Int), NoSummary) {
  use <- bool.guard(cuts == [], Error(NoReduction))
  let limit = bounds.input_tokens
  // The summary message is the prefix, the text of the reserved size and the
  // room around the message.
  let prefix = size.estimate(User(working_copy.summary_prefix))
  let share = int.min(limit / summary_share, summary_bytes_limit)
  let #(available, weigh) = case bounds.summary_input {
    None -> #(limit - instruction_tokens(limit), weight)
    Some(input) -> #(input - instruction_limit, fn(line: Line) {
      size.estimate(line.message)
    })
  }
  let short_tail = int.min(limit / 4, tail_limit)
  let initial = #(Error(NoReduction), lines, 0, 0, edits)
  let #(choice, _, _, _, _) =
    list.fold_until(cuts, initial, fn(state, cut) {
      let #(choice, remaining, source, asked, edits) = state
      let position = cut.position
      let #(batch, remaining) =
        list.split_while(remaining, fn(line) { line.sequence <= position })
      let source = source + tokens(batch)
      let #(extra, edits) = working_copy.advance(edits, batch, position)
      let asked =
        list.fold(batch, asked + extra, fn(cost, line) { cost + weigh(line) })
      let beside = stays(position)
      let tail = size - source
      let removed = source - beside - prefix
      let room = limit - opening - prefix - tail - beside
      let request = { available - asked } * summary_bytes_per_token
      // A refused copy may be far below the limit. Aim to save half the
      // replaceable text even if the summary's usual share exceeds it.
      let allowance = case bounds.force {
        True -> int.min(share, int.max(summary_floor_bytes, removed / 2))
        False -> share
      }
      let bytes = case room >= summary_floor_bytes {
        True -> int.min(room, int.min(allowance, request))
        False -> int.min(allowance, request)
      }
      case choice {
        Error(_)
          if request < summary_floor_bytes
          && allowance >= summary_floor_bytes
          && removed > summary_floor_bytes
        ->
          list.Continue(#(
            Error(SourceTooLarge),
            remaining,
            source,
            asked,
            edits,
          ))
        _ if bytes < summary_floor_bytes || bytes >= removed ->
          list.Continue(#(choice, remaining, source, asked, edits))
        _ -> {
          let candidate = #(Ok(#(cut, bytes)), remaining, source, asked, edits)
          let preferred = case bounds.force {
            True -> bytes >= forced_target_bytes
            False -> tail <= short_tail && room >= summary_floor_bytes
          }
          // If no preferred cut fits, use the last reducing step that
          // fits the summary request, then plan again.
          case preferred {
            True -> list.Stop(candidate)
            False -> list.Continue(candidate)
          }
        }
      }
    })
  choice
}

fn after(lines: List(Line), cut: Int) -> List(Line) {
  list.drop_while(lines, fn(line) { line.sequence <= cut })
}
