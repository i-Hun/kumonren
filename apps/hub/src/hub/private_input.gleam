//// Records the original private input for a newly accepted message.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/wiki_extract
import hub/written_agent
import pog
import registry
import session_activity
import skill_hub
import storage
import wiki_collection

pub fn record(
  tx: pog.Connection,
  session_id: String,
  sequence: Int,
  person person: String,
  name name: String,
  text text: String,
  first_party first_party: Bool,
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(case first_party {
    True -> {
      // Attachment-only messages have no typed prefix in their inbox body.
      let bytes = case string.trim(text) {
        "" -> 0
        _ -> bit_array.from_string(text) |> bit_array.byte_size
      }
      session_activity.mark_personal_chat(
        tx,
        session_id:,
        sequence:,
        author: person,
        bytes:,
      )
    }
    False -> Ok(Nil)
  })
  use <- bool.guard(!wiki_extract.safe(text), Ok(Nil))
  use named <- result.try(named_at(tx, session_id, None))
  use <- bool.guard(named, Ok(Nil))
  wiki_collection.message(tx, person, session_id, name, sequence, text)
}

/// A dated receipt can precede a late legacy choice. For a new input or
/// undated legacy evidence, a present named choice is enough to exclude it.
pub fn named_at(
  tx: pog.Connection,
  session_id: String,
  source_at: Option(Timestamp),
) -> Result(Bool, storage.Failure) {
  use selected <- result.map(
    skill_hub.chosen_agents(tx, [session_id])
    |> result.map_error(fn(reason) {
      case reason {
        registry.TryAgain -> storage.Unavailable
        registry.Invalid(_)
        | registry.NotFound
        | registry.DraftExists(_)
        | registry.ReviewBusy(_)
        | registry.VersionNotNext(_)
        | registry.WrongState(_)
        | registry.TextChanged
        | registry.LabelMoved
        | registry.Failed(_) ->
          storage.Defect("private input: " <> string.inspect(reason))
      }
    }),
  )
  case dict.get(selected, session_id) {
    Ok(agent) ->
      written_agent.personal_scope(agent.scope)
      && case source_at {
        Some(at) -> timestamp.compare(at, agent.chosen_at) != order.Lt
        None -> True
      }
    Error(Nil) -> False
  }
}
