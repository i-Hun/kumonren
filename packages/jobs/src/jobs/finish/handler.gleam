//// Slice: record how an attempt ended. Only its holder may do that.

import jobs/domain.{type Claim, type Outcome}
import jobs/ports.{type JobStore, type StoreError}

pub type Refusal {
  /// The lease ran out and another worker took the job, or it is closed.
  ClaimLost
  Store(StoreError)
}

pub fn handle(
  store: JobStore,
  claim: Claim,
  outcome: Outcome,
) -> Result(Nil, Refusal) {
  case store.finish(claim, domain.ending(claim, outcome)) {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(ClaimLost)
    Error(error) -> Error(Store(error))
  }
}
