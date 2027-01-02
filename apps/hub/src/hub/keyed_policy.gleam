//// Granted writes have no undo contract. They require a human answer when
//// the installation or a personal choice requires that question. Only a
//// deletion is critical: the other writes ask in Limited mode, or where the
//// person set by hand to be asked about what cannot be undone.

import gleam/dict
import gleam/list
import gleam/option.{Some}
import gleam/result
import hub/autonomy
import hub/ceiling
import hub/context.{type Context, Context}
import hub/keyed_get.{type Failure, type Review, HumanYes, Proceed, Unavailable}
import hub/person_calls
import person_autonomy.{Final}

pub fn review(
  context: Context,
  session_id: String,
  method: String,
) -> Result(Review, Failure) {
  use context <- result.try(
    ceiling.of_session(context, context.database, session_id)
    |> result.replace_error(Unavailable),
  )
  // Only deletion is critical. Other writes still use the person's rules.
  let context = case
    context.autonomy == autonomy.Critical && method != "DELETE"
  {
    True -> Context(..context, autonomy: autonomy.Full)
    False -> context
  }
  case autonomy.asks(context.autonomy, undo: autonomy.CannotBeTakenBack) {
    True -> Ok(HumanYes)
    False -> {
      use governed <- result.map(
        person_calls.of(context, session_id)
        |> result.replace_error(Unavailable),
      )
      case asks(governed, method) {
        True -> HumanYes
        False -> Proceed
      }
    }
  }
}

fn asks(governed: person_calls.Governed, method: String) -> Bool {
  let asks = person_calls.asks(governed, "bash", Some(Final))
  case governed {
    person_calls.ByLevel -> asks
    person_calls.ByPerson(resolved:, ..) | person_calls.ByProgram(resolved:) ->
      asks
      && {
        method == "DELETE"
        || resolved.careful
        || list.contains(resolved.explicit_asks, Final)
        || dict.has_key(resolved.tools, "bash")
      }
  }
}
