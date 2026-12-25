//// Tells the program of a key what became of its turns, in the transaction of the
//// change. A turn in a conversation of a person tells nobody.

import api_keys
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import pog
import rights
import sessions
import storage.{type Failure}
import webhooks

/// For `sessions.postgres_turns_telling`.
pub fn ended(
  tx: pog.Connection,
  session_id: String,
  turn_id: String,
  ending: sessions.Ending,
) -> Result(Nil, Failure) {
  let state = case ending {
    sessions.EndedDone -> webhooks.Done
    sessions.EndedFailed -> webhooks.Failed
    sessions.EndedStopped -> webhooks.Stopped
  }
  tell(tx, session_id, turn_id, state)
}

/// The agent has asked its person something.
pub fn waits(
  tx: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Failure) {
  tell(tx, session_id, turn_id, webhooks.WaitsForPerson)
}

fn tell(
  tx: pog.Connection,
  session_id: String,
  turn_id: String,
  state: webhooks.State,
) -> Result(Nil, Failure) {
  use payer <- result.try(
    api_keys.payer(tx, session_id:)
    |> result.map_error(fn(trouble) {
      case trouble {
        api_keys.TryAgain -> storage.Unavailable
        api_keys.Failed(detail:) -> storage.Defect(detail)
      }
    }),
  )
  case payer {
    None -> Ok(Nil)
    Some(api_keys.Payer(key_id:, ..)) -> {
      use name <- result.try(
        rights.session_name(tx, session_id:)
        |> result.map_error(fn(refusal) {
          case refusal == rights.TryAgain {
            True -> storage.Unavailable
            False -> storage.Defect(string.inspect(refusal))
          }
        }),
      )
      // The local user names a session by its id, and `rights` does not know it.
      let name = option.unwrap(name, session_id)
      let conversation = api_keys.own_name(key_id, name)
      webhooks.add(tx, key_id:, turn_id:, conversation:, state:)
    }
  }
}
