import gleam/option
import tasks/checks
import tasks/domain.{Attempt, BlockedBy, NeedsInput}
import tasks/end_attempt/postgres
import tasks/end_attempt/sql.{SubmissionClaimsRow}
import tasks/failure
import tasks/postgres as shared

pub fn a_block_needs_a_note_test() -> Nil {
  assert checks.check_ending(BlockedBy(NeedsInput, "", option.None))
    == Error(domain.Invalid("note"))
}

pub fn ending_an_attempt_needs_a_board_id_test() -> Nil {
  assert checks.check_attempt(Attempt("", "t", 1))
    == Error(domain.Invalid("board_id"))
}

pub fn a_result_with_a_zero_character_is_refused_test() -> Nil {
  assert checks.check_result(option.Some("a\u{0000}"))
    == Error(domain.Invalid("result"))
}

pub fn a_recovered_cycle_keeps_one_binding_on_the_proven_claim_chain_test() -> Nil {
  let none = option.None
  let first =
    SubmissionClaimsRow(
      1,
      "agent/ann",
      "start",
      option.Some("expired"),
      none,
      none,
      none,
    )
  let next =
    SubmissionClaimsRow(
      2,
      "agent/ann/1",
      shared.recovery_key("t", 1),
      none,
      option.Some("session"),
      option.Some("cycle"),
      option.Some("ann"),
    )
  let attempt = Attempt("b", "t", 2)
  let check = fn(rows) { postgres.lineage(rows, attempt, 1, "ann") }
  assert check([first, next]) == Ok(option.Some(next))
  let denied = Error(failure.Refused(domain.NotAllowed))
  assert check([first, SubmissionClaimsRow(..next, claim_key: "other")])
    == denied
  assert check([
      SubmissionClaimsRow(..first, outcome: option.Some("released")),
      next,
    ])
    == denied
  assert check([first, SubmissionClaimsRow(..next, worker_id: "agent/bo/1")])
    == denied
  assert check([first, SubmissionClaimsRow(..next, starter: option.Some("bo"))])
    == denied
  let original =
    SubmissionClaimsRow(
      ..first,
      session_id: next.session_id,
      turn_id: option.Some("old"),
      starter: next.starter,
    )
  assert check([original, next]) == denied
  let unbound =
    SubmissionClaimsRow(..next, session_id: none, turn_id: none, starter: none)
  assert check([original, unbound]) == Ok(option.Some(original))
  assert check([first, unbound]) == Ok(option.None)
  assert check([first]) == denied
  let expired = SubmissionClaimsRow(..next, outcome: option.Some("expired"))
  let third =
    SubmissionClaimsRow(
      ..next,
      claim_no: 3,
      claim_key: shared.recovery_key("t", 2),
      session_id: none,
      turn_id: none,
      starter: none,
    )
  let third_attempt = Attempt("b", "t", 3)
  assert postgres.lineage([first, expired, third], third_attempt, 1, "ann")
    == Ok(option.Some(expired))
  assert postgres.lineage([first, third], third_attempt, 1, "ann") == denied
  assert check([first, expired]) == denied
}
