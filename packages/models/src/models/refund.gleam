//// Which failed sends surely cost nothing, so that their money goes back at
//// once. Any doubt keeps the money held until the operator settles it. This is
//// stricter than `retry.may_have_answered`: work can be billed without an answer.

import gleam/list
import models/domain
import models/ports

/// The provider took no request: nothing was read or made. A 403 is not among
/// them, because some providers bill for a content that their policy forbids.
const unbilled_statuses = [401, 404]

/// The same, when the body is a lone refusal. An internal error (500) is not
/// among them, because a gateway says it also when it lost an answer. Neither
/// are the refusals of the input (400, 413, 422) and of a long context: some
/// providers bill for reading it.
const unbilled_refusals = [429, 503, 529]

pub fn is_unbilled(failure: domain.Failure) -> Bool {
  case failure {
    domain.NotConnected | domain.Unusable(_) -> True
    domain.Refused(status:, ..) ->
      list.contains(unbilled_statuses, status)
      || list.contains(unbilled_refusals, status)
    domain.Unproven(status:, ..) -> list.contains(unbilled_statuses, status)
    domain.ContextOverflow | domain.Lost(_) -> False
  }
}

/// Returns the money of the send if it was surely not billed. The send still
/// counts as a request of its turn, and nothing else is sent under its id.
pub fn after(
  meter: ports.Meter,
  request_id: String,
  failure: domain.Failure,
) -> Nil {
  case is_unbilled(failure) {
    True -> meter.refund(request_id, domain.failure_code(failure))
    False -> Nil
  }
}
