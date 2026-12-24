import gleam/list
import gleam/option
import tasks/claim/handler
import tasks/domain.{ClaimRequest}
import tasks/fake
import tasks/ports

pub fn a_bad_claim_never_reaches_the_store_test() {
  let store = fake.unreachable()
  let good = ClaimRequest("b", "t", "w", "k", 60, option.None)
  use #(given, field) <- list.each([
    #(ClaimRequest(..good, board_id: ""), "board_id"),
    #(ClaimRequest(..good, task_id: ""), "task_id"),
    #(ClaimRequest(..good, worker_id: ""), "worker_id"),
    #(ClaimRequest(..good, claim_key: ""), "claim_key"),
    #(ClaimRequest(..good, ttl_seconds: 0), "ttl_seconds"),
    #(ClaimRequest(..good, ttl_seconds: 86_401), "ttl_seconds"),
  ])
  assert handler.handle(store, given)
    == Error(ports.Refused(domain.Invalid(field)))
}
