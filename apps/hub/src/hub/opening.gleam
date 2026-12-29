//// Whether a claimed turn may go on with the reports of this hub. The reports
//// decide which agent a turn has, and its journal belongs to that agent.

import gleam/option.{None, Some}
import gleam/string
import history
import hub/context.{type Context}
import hub/replay/input
import wisp

/// A first claim has no journal yet. An opening that is absent or cannot be read
/// says nothing, so the turn goes on. After an error nobody knows now.
pub fn has_reports_of_now(
  context: Context,
  turn_id: String,
  claim_number: Int,
) -> Result(Bool, history.Refusal) {
  case claim_number > 1 {
    False -> Ok(True)
    True ->
      case history.opening(context.database, turn_id:) {
        Ok(None) -> Ok(True)
        Ok(Some(replay)) ->
          case input.read(replay) {
            Ok(input.Opening(reports:, ..)) -> Ok(reports == context.reports)
            Ok(input.Completion(..))
            | Ok(input.Reports(_))
            | Ok(input.Record)
            | Error(_) -> Ok(True)
          }
        Error(refusal) -> {
          wisp.log_error("opening of a turn: " <> string.inspect(refusal))
          Error(refusal)
        }
      }
  }
}
