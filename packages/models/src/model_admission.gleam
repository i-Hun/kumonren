//// Adds a cap to a guarded model meter before the ordinary money is reserved.

import models/complete/usage
import models/ports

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
