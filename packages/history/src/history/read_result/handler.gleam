//// Slice: read a tool result in full, part by part. The working copy may hold
//// only an excerpt of it.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import history/domain.{
  CallHeld, CallStarted, Compacted, ModelReply, Said, System, ToolResult, User,
}
import history/excerpt
import history/read_result/postgres
import history/store.{type StoreError}
import pog.{type Connection} as _

/// Which part of which result to read.
pub type Command {
  /// `result` is the number of the event, `offset` and `bytes` choose the part.
  Command(turn_id: String, result: Int, offset: Int, bytes: Int)
}

/// Whole characters, so it may be a few bytes shorter than asked.
pub type Part {
  /// `next` is the offset of the part after this one.
  Part(content: String, next: Option(Int), total_bytes: Int)
}

/// Why there is no part.
pub type Refusal {
  Rejected(domain.Invalid)
  /// This turn has no tool result with that number.
  UnknownResult
  TryAgain
  Failed(detail: String)
}

/// The longest character. A smaller part could be empty and never end.
const bytes_minimum = 4

/// `offset` has to be 0 or the `next` of an earlier part.
pub fn handle(database: Connection, command: Command) -> Result(Part, Refusal) {
  use _ <- result.try(
    domain.check_turn_id(command.turn_id) |> result.map_error(Rejected),
  )
  use <- bool.guard(
    command.bytes < bytes_minimum,
    Error(Rejected(domain.InvalidNumber)),
  )
  use found <- result.try(
    postgres.find(database, command.turn_id, command.result)
    |> result.map_error(store_refusal),
  )
  case found {
    None -> Error(UnknownResult)
    Some(recorded) ->
      case recorded.event {
        Said(ToolResult(content:, ..)) ->
          part(content, command.offset, command.bytes)
          |> result.replace_error(Rejected(domain.InvalidNumber))
        Said(System(_))
        | Said(User(_))
        | Said(ModelReply(..))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> Error(UnknownResult)
      }
  }
}

pub fn part(
  content: String,
  offset: Int,
  bytes: Int,
) -> Result(Part, excerpt.NoBorder) {
  use rest <- result.map(excerpt.from(content, offset))
  let part = excerpt.head(rest, bytes)
  let next = case part == rest {
    True -> None
    False -> Some(offset + excerpt.size(part))
  }
  Part(content: part, next:, total_bytes: excerpt.size(content))
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    store.StoreUnavailable -> TryAgain
    store.StoreDefect(detail:) -> Failed(detail)
    store.StoreRefused(_) -> Failed("a read was refused")
  }
}
