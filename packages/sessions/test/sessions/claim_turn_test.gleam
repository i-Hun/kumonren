//// Behaviour of the claim slice with a fake store. No database needed.

import sessions/claim_turn/handler
import sessions/domain
import sessions/fake
import sessions/ports
import sessions/refusal

fn store(
  claim: fn(domain.Claim) -> Result(domain.Claimed, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(..fake.turns(), claim:)
}

fn unreachable() -> ports.TurnStore {
  store(fn(_) { Error(ports.StoreDefect("the store must not be called")) })
}

const command =
  handler.Command(
    claim_key: "worker-1",
    lease_seconds: 60,
    sandboxes: domain.WithSandboxes,
  )

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(unreachable(), command)
  invalid
}

pub fn the_waiting_turn_is_claimed_with_its_question_test() -> Nil {
  let seen = fn(request) {
    let assert #("worker-1", 60, domain.WithSandboxes) =
      domain.claim_parts(request)
    Ok(domain.Claimed(
      turn_id: "t-1",
      session_id: "s-1",
      question: "why?",
      claim_number: 1,
      sandbox_name: "local",
    ))
  }
  assert handler.handle(store(seen), command)
    == Ok(domain.Claimed(
      turn_id: "t-1",
      session_id: "s-1",
      question: "why?",
      claim_number: 1,
      sandbox_name: "local",
    ))
}

pub fn nothing_to_claim_is_an_answer_test() -> Nil {
  let empty = fn(_) { Ok(domain.NothingToClaim) }
  assert handler.handle(store(empty), command) == Ok(domain.NothingToClaim)
}

pub fn a_busy_sandbox_means_no_work_test() -> Nil {
  let busy = fn(_) { Error(ports.StoreRefused(domain.SandboxBusy)) }
  assert handler.handle(store(busy), command) == Ok(domain.NothingToClaim)
}

pub fn a_finished_claim_is_refused_test() -> Nil {
  let finished = fn(_) { Error(ports.StoreRefused(domain.ClaimFinished)) }
  assert handler.handle(store(finished), command)
    == Error(refusal.ClaimFinished)
}

pub fn a_retry_stays_try_again_test() -> Nil {
  let busy = fn(_) { Error(ports.StoreRefused(domain.Retry)) }
  assert handler.handle(store(busy), command) == Error(refusal.TryAgain)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.handle(store(fn(_) { Error(ports.StoreUnavailable) }), command)
    == Error(refusal.TryAgain)
  let defect = fn(_) { Error(ports.StoreDefect("x")) }
  assert handler.handle(store(defect), command)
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
