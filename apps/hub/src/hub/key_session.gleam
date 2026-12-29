//// Whether the key of a conversation still works. Asked at every step of a turn,
//// so a revoked key stops what its program has begun.

import api_keys
import delegation
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/paying_session
import wisp

/// `ended` when the program may go on no more, `unknown` when nobody knows now.
/// A conversation of a person has no key that could end.
pub fn works(
  context: Context,
  session_id: String,
  ended ended: error,
  unknown unknown: error,
) -> Result(Nil, error) {
  use paying <- result.try(
    paying_session.of(context.database, session_id)
    |> result.replace_error(unknown),
  )
  payer_works(context, paying, ended:, unknown:)
}

/// `works`, which also reads and hands on the split of this conversation.
pub fn works_split(
  context: Context,
  session_id: String,
  ended ended: error,
  unknown unknown: error,
) -> Result(Option(delegation.Split), error) {
  use split <- result.try(
    delegation.of_part(context.database, session_id)
    |> result.replace_error(unknown),
  )
  use paying <- result.try(
    paying_session.of_read(context.database, session_id, split)
    |> result.replace_error(unknown),
  )
  payer_works(context, paying, ended:, unknown:)
  |> result.replace(split)
}

fn payer_works(
  context: Context,
  paying: String,
  ended ended: error,
  unknown unknown: error,
) -> Result(Nil, error) {
  case api_keys.payer(context.database, session_id: paying) {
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
