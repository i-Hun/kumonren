//// Whether the key of a conversation still works. Asked at every step of a turn,
//// so a revoked key stops what its program has begun.

import api_keys
import gleam/option.{None, Some}
import hub/context.{type Context}
import wisp

/// `ended` when the program may go on no more, `unknown` when nobody knows now.
/// A conversation of a person has no key that could end.
pub fn works(
  context: Context,
  session_id: String,
  ended ended: error,
  unknown unknown: error,
) -> Result(Nil, error) {
  case api_keys.payer(context.db, session_id:) {
    Ok(None) -> Ok(Nil)
    Ok(Some(payer)) ->
      case payer.state {
        api_keys.Works -> Ok(Nil)
        api_keys.Expired | api_keys.Revoked -> Error(ended)
      }
    Error(trouble) -> {
      log(trouble)
      Error(unknown)
    }
  }
}

/// A database that is away is no defect.
pub fn log(trouble: api_keys.Trouble) -> Nil {
  case trouble {
    api_keys.TryAgain -> Nil
    api_keys.Failed(detail:) -> wisp.log_error("api keys: " <> detail)
  }
}
