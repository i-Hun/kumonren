import gleam/list
import gleam/option.{Some}
import gleam/string
import tasks/checks
import tasks/domain.{ClaimRequest}

pub fn a_bad_claim_is_refused_test() -> Nil {
  let good = ClaimRequest("b", "t", "w", "k", 60, option.None, option.None)
  use #(given, field) <- list.each([
    #(ClaimRequest(..good, board_id: ""), "board_id"),
    #(ClaimRequest(..good, task_id: ""), "task_id"),
    #(ClaimRequest(..good, worker_id: ""), "worker_id"),
    #(ClaimRequest(..good, claim_key: ""), "claim_key"),
    #(ClaimRequest(..good, assignee: Some("")), "assignee"),
    #(ClaimRequest(..good, assignee: Some(string.repeat("a", 129))), "assignee"),
    #(ClaimRequest(..good, assignee: Some("a\u{0000}")), "assignee"),
    #(ClaimRequest(..good, ttl_seconds: 0), "ttl_seconds"),
    #(ClaimRequest(..good, ttl_seconds: 86_401), "ttl_seconds"),
  ])
  assert checks.check_claim(given) == Error(domain.Invalid(field))
}
