//// What the reports of the operator read. Pure data.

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
