//// What the reports of the operator read. Pure data.

import gleam/option.{type Option}

/// Measurements of one reservation. A missing charge is not a zero price.
pub type Attempt {
  Attempt(
    request_id: String,
    latency_ms: Option(Int),
    cached_input_tokens: Option(Int),
    cost_micro: Option(Int),
  )
}

/// The sent and settled requests under one key.
pub type Spend {
  Spend(key: String, requests: Int, settled_micro: Int, unsettled_micro: Int)
}

/// A request that was sent and is not settled.
pub type Unsettled {
  Unsettled(
    request_id: String,
    turn_id: String,
    route: String,
    maximum_micro: Int,
    age_seconds: Int,
  )
}

/// A budget whose counters are not explained by its records.
pub type Drift {
  Drift(
    account: String,
    period: String,
    settled_micro: Int,
    charged_micro: Int,
    reserved_micro: Int,
    held_micro: Int,
    /// Requests that are settled without a charge, or charged without being
    /// settled.
    mismatched_requests: Int,
  )
}
