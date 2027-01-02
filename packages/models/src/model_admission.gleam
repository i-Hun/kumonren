//// Adds a cap to a guarded model meter before the ordinary money is reserved.

import gleam/bool
import gleam/result
import models/complete/usage
import models/ports
import storage

pub type Decision =
  usage.Decision

pub type Reservation =
  ports.Reserve

/// These additional accounts count for the same usage reservation.
pub const allow = usage.Allow

/// Commits the refusal without making a reservation.
pub const deny = usage.Deny

pub const guarded_meter = usage.guarded_with_cap

pub const guarded_meter_with_headroom = usage.guarded_with_cap_and_headroom

/// An engine that takes over a turn may word the last request differently, as
/// after an upgrade. `ours` says whether its present owner reserved that request.
/// If not, the request goes on under its next id; within one claim the same id
/// with another input stays refused.
pub fn passing_superseded(
  meter: ports.Meter,
  reserved: fn(List(String)) -> Result(List(String), storage.Failure),
  ours: fn(Reservation) -> Result(Bool, storage.Failure),
) -> ports.Meter {
  let replay =
    ports.LastSaved(fn(ids) {
      reserved(ids) |> result.replace_error(ports.AnswersUnavailable)
    })
  ports.Meter(..meter, replay:, reserve: fn(request) {
    use refusal <- result.try_recover(meter.reserve(request))
    use <- bool.guard(refusal != ports.RequestIdReused, Error(refusal))
    case ours(request) {
      Ok(True) -> Error(refusal)
      Ok(False) -> Error(ports.Superseded)
      Error(_) -> Error(ports.MeterUnavailable)
    }
  })
}
