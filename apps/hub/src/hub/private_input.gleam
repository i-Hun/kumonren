//// Records the original private input for a newly accepted message.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/result
import gleam/string
import hub/wiki_extract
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
  use selected <- result.try(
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
  let named = case dict.get(selected, session_id) {
    Ok(agent) -> string.starts_with(agent.scope, "personal/")
    Error(Nil) -> False
  }
  use <- bool.guard(named, Ok(Nil))
  wiki_collection.message(tx, person, session_id, name, sequence, text)
}
