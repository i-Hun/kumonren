//// Validation and claim refusal mapping. No database needed.

import sessions
import sessions/claim_turn/handler
import sessions/domain
import sessions/ports
import sessions/refusal
import sessions/support

const command =
  handler.Command(
    claim_key: "worker-1",
    lease_seconds: 60,
    sandboxes: domain.WithSandboxes,
  )

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(sessions.postgres_turns(support.offline()), command)
  invalid
}

pub fn a_busy_sandbox_means_no_work_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.SandboxBusy))
    == Ok(domain.NothingToClaim)
}

pub fn a_finished_claim_is_refused_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.ClaimFinished))
    == Error(refusal.ClaimFinished)
}

pub fn a_retry_stays_try_again_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.Retry))
    == Error(refusal.TryAgain)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.store_refusal(ports.StoreUnavailable)
    == Error(refusal.TryAgain)
  assert handler.store_refusal(ports.StoreDefect("x"))
    == Error(refusal.StoreDefect("x"))
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert refused(handler.Command(..command, claim_key: ""))
    == domain.InvalidClaimKey
  assert refused(handler.Command(..command, claim_key: "a b"))
    == domain.InvalidClaimKey
  assert refused(handler.Command(..command, claim_key: "ж"))
    == domain.InvalidClaimKey
  assert refused(handler.Command(..command, claim_key: "a\nb"))
    == domain.InvalidClaimKey
  assert refused(handler.Command(..command, lease_seconds: 0))
    == domain.InvalidLease
  assert refused(handler.Command(..command, lease_seconds: 3601))
    == domain.InvalidLease
}
