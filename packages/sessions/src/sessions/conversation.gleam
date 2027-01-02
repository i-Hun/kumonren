//// The working copy of the ended exchanges before a turn. The owning
//// session and the upper bound both come from the turn, never the engine.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/domain
import sessions/refusal.{type Refusal}
import sessions/sql
import storage
import turn_progress

/// A history segment has a sequence, user messages, and a reply ("" if absent).
pub type Conversation {
  Conversation(
    summary: Option(String),
    /// The questions and corrections of the exchanges that the summary covers.
    said: List(String),
    exchanges: List(#(Int, List(String), String)),
    /// A person asked to summarise the exchanges through this one, and the
    /// summary does not cover it yet.
    compact: Option(Int),
    /// Those of `exchanges` whose turn ended without an answer: the sequence,
    /// the turn and the code of its failure, "" when the person stopped it.
    unfinished: List(#(Int, String, String)),
  )
}

/// Where a turn stands, and how far the summary that it sees goes.
type Place {
  Place(
    session_id: String,
    position: Int,
    through: Int,
    summary: Option(String),
    compact: Option(Int),
  )
}

fn latest(
  database: pog.Connection,
  turn_id: String,
) -> Result(Option(Place), storage.Failure) {
  use rows <- result.map(
    sql.latest_summary(database, turn_id) |> result.map_error(storage.failure),
  )
  case rows.rows {
    [row, ..] ->
      Some(
        Place(
          session_id: row.session_id,
          position: row.message_position,
          through: row.through_position,
          summary: case row.body {
            "" -> None
            body -> Some(body)
          },
          compact: case row.compact_position {
            0 -> None
            asked -> Some(asked)
          },
        ),
      )
    [] -> None
  }
}

/// The newest summary before this turn and the exchanges that it does not
/// cover.
pub fn read(
  database: pog.Connection,
  turn_id: String,
) -> Result(Conversation, storage.Failure) {
  use place <- result.try(latest(database, turn_id))
  case place {
    None -> Ok(Conversation(None, [], [], None, []))
    // No message lies before the turn.
    Some(Place(position:, summary:, ..)) if position <= 1 ->
      Ok(Conversation(summary, [], [], None, []))
    Some(Place(session_id:, position:, through:, summary:, compact:)) -> {
      use rows <- result.map(
        sql.list_exchanges(database, session_id, through, position)
        |> result.map_error(storage.failure),
      )
      let #(covered, open) =
        list.split_while(rows.rows, fn(row) { row.slot <= through })
      let words = fn(row: sql.ListExchangesRow) {
        case row.copied_attachment, row.question {
          True, _ -> [domain.copied_attachment_notice]
          False, "" -> row.corrections
          False, text -> [text, ..row.corrections]
        }
      }
      Conversation(
        summary,
        list.flat_map(covered, words),
        list.map(open, fn(row) { #(row.sequence, words(row), row.answer) }),
        option.then(compact, fn(asked) {
          // The exchange that was the last one then may be taken back since.
          list.filter(open, fn(row) { row.slot <= asked })
          |> list.last
          |> result.map(fn(row) { row.sequence })
          |> option.from_result
        }),
        list.filter_map(open, fn(row) {
          case row.unfinished_turn {
            "" -> Error(Nil)
            turn -> Ok(#(row.sequence, turn, row.failure_code))
          }
        }),
      )
    }
  }
}

/// The done turn of the session that ran before this one.
pub fn previous_turn(
  database: pog.Connection,
  turn_id: String,
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(
    sql.previous_turn(database, turn_id) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> Some(row.turn_id)
    [] -> None
  }
}

/// The newest ended turns before this one, each with the number of its message.
pub fn earlier_turns(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(#(Int, String)), storage.Failure) {
  use found <- result.map(
    sql.earlier_turns(database, turn_id) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.message_sequence, row.turn_id) })
}

/// The summary saved under this key and the last message sequence that it
/// covers.
pub fn find(
  transaction: pog.Connection,
  turn_id: String,
  key: String,
) -> Result(Option(#(Int, String)), storage.Failure) {
  use found <- result.map(
    sql.find_summary(transaction, turn_id, key)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> Some(#(row.through_sequence, row.body))
    [] -> None
  }
}

fn failed(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> refusal.TryAgain
    storage.Constraint(name) -> refusal.StoreDefect(name)
    storage.Defect(detail) -> refusal.StoreDefect(detail)
  }
}

/// Called under the session and turn locks in the claim transaction. Check
/// replay before progress, even if a later round has advanced the cut.
pub fn save(
  transaction: pog.Connection,
  turn_id: String,
  key: String,
  through: Int,
  text: String,
) -> Result(Nil, Refusal) {
  use found <- result.try(
    find(transaction, turn_id, key) |> result.map_error(failed),
  )
  case found {
    Some(#(cut, body)) if cut == through && body == text -> Ok(Nil)
    Some(_) -> Error(refusal.RequestKeyReused)
    None -> {
      use place <- result.try(
        latest(transaction, turn_id) |> result.map_error(failed),
      )
      // After a reorder, only the query can compare the cut by position.
      let covered = case place {
        Some(place) -> place.through
        None -> 0
      }
      use saved <- result.try(
        sql.save_summary(transaction, turn_id, key, through, text, covered)
        |> result.map_error(storage.failure)
        |> result.map_error(failed),
      )
      case saved.rows {
        [] -> Error(refusal.Rejected(domain.InvalidSequence))
        [_, ..] ->
          turn_progress.advance(transaction, turn_id, "summary", 0)
          |> result.map_error(failed)
      }
    }
  }
}
