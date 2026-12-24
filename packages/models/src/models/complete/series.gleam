//// The request ids of one series of sends: the saved answer of an id, and
//// whether its send may go out now. Pure: it only asks the ports.

import gleam/int
import gleam/option.{type Option}
import gleam/result
import models/complete/retry
import models/ports

pub type Permission {
  Send
  /// Sent too long ago to be in flight still, and without a saved answer.
  Abandoned
  /// Its money returned before it was sent, so nothing went out under the id.
  Released
}

/// The error says why the store could not be read.
pub fn find(
  answers: ports.Answers,
  request_id: String,
) -> Result(Option(ports.SavedAnswer), String) {
  answers.find(request_id)
  |> result.map_error(fn(error) {
    case error {
      ports.AnswersUnavailable -> "store unreachable"
      ports.AnswersFailed(detail:) -> detail
    }
  })
}

/// Marks the request sent. A young send may still answer, so its refusal
/// stands.
pub fn permit(
  meter: ports.Meter,
  policy: retry.Policy,
  request_id: String,
) -> Result(Permission, ports.MeterError) {
  case meter.mark_sent(request_id) {
    Ok(Nil) -> Ok(Send)
    Error(error) ->
      case error {
        ports.AlreadyReleased -> Ok(Released)
        ports.AlreadyRequested -> {
          use age_ms <- result.try(meter.sent_age_ms(request_id))
          case age_ms > retry.abandoned_after_ms(policy) {
            True -> Ok(Abandoned)
            False -> Error(error)
          }
        }
        ports.AdmissionDenied(..)
        | ports.BudgetExhausted
        | ports.PersonLimitReached
        | ports.TeamLimitReached
        | ports.KeyLimitReached
        | ports.TurnLimitReached
        | ports.TurnRequestsExhausted
        | ports.RequestIdReused
        | ports.MeterUnavailable
        | ports.MeterRefused(..) -> Error(error)
      }
  }
}

/// The first attempt keeps the request id of the caller, every next one adds
/// its number. The engine key has no `/`, so a repeat of the caller starts at
/// attempt 1 and passes on only over abandoned and released ids.
pub fn attempt_id(request_id: String, number: Int) -> String {
  case number {
    1 -> request_id
    _ -> request_id <> "/" <> int.to_string(number)
  }
}
