//// What a turn under its lock allows, without a database.

import gleam/list
import gleam/option.{type Option, None, Some}
import sessions/decisions.{Current, TurnContent}
import sessions/domain
import sessions/stored_state

fn content(
  state: domain.State,
  claim: Option(decisions.Current),
) -> decisions.TurnContent {
  TurnContent(
    turn_id: "t-1",
    session_id: "s-1",
    question: "why?",
    state:,
    claim:,
  )
}

/// The turn is claimed for the second time.
fn claimed(
  state: domain.State,
  lease: decisions.Lease,
) -> Option(decisions.TurnContent) {
  Some(content(
    state,
    Some(Current(
      key: "worker-2",
      number: 2,
      lease:,
      interruption: decisions.InTime,
    )),
  ))
}

fn unclaimed(state: domain.State) -> Option(decisions.TurnContent) {
  Some(content(state, None))
}

const done = domain.Done(answer: "answer", private_draft: "draft")

const failed = domain.Failed(code: "engine_crashed")

fn complete(
  claim_number: Int,
  answer: String,
  draft: String,
) -> domain.Complete {
  let assert Ok(request) = domain.complete("t-1", claim_number, answer, draft)
  request
}

fn fail(claim_number: Int, code: String) -> domain.Fail {
  let assert Ok(request) = domain.fail("t-1", claim_number, code)
  request
}

fn renew(claim_number: Int) -> domain.Renew {
  let assert Ok(request) = domain.renew("t-1", claim_number, 60)
  request
}

pub fn open_decisions_test() -> Nil {
  assert decisions.decide_open(Some("first"), None)
    == decisions.OpenReplay("first")
  assert decisions.decide_open(None, Some(#("s-2", 1)))
    == decisions.OpenRefuse(domain.TurnIdReused)
  assert decisions.decide_open(None, None) == decisions.OpenWrite
}

pub fn claim_decisions_test() -> Nil {
  let write = fn(claim_number) {
    decisions.ClaimWrite("t-1", "s-1", "why?", claim_number)
  }
  assert decisions.decide_claim(None, unclaimed(domain.Running)) == write(1)
  // An expired turn is taken over with the next number.
  assert decisions.decide_claim(
      None,
      claimed(domain.Running, decisions.Expired),
    )
    == write(3)
  assert decisions.decide_claim(None, None) == decisions.ClaimNothing
  // A retry only replays a live claim; it never starts a new lease.
  assert decisions.decide_claim(claimed(domain.Running, decisions.Live), None)
    == decisions.ClaimReplay("t-1", "s-1", "why?", 2)
  assert decisions.decide_claim(
      claimed(domain.Running, decisions.Expired),
      None,
    )
    == decisions.ClaimRefuse(domain.ClaimFinished)
  // A turn that must not run waits for no engine.
  assert decisions.decide_claim(
      None,
      claimed(domain.Stopping, decisions.Expired),
    )
    == decisions.ClaimNothing
  assert decisions.decide_claim(None, unclaimed(domain.Stopped))
    == decisions.ClaimNothing
  use state <- list.each([done, failed, domain.Stopping, domain.Stopped])
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert decisions.decide_claim(claimed(state, lease), None)
    == decisions.ClaimRefuse(domain.ClaimFinished)
}

pub fn complete_decisions_test() -> Nil {
  let request = complete(2, "answer", "draft")
  let refuse = decisions.CompleteRefuse
  assert decisions.decide_complete(request, None) == refuse(domain.UnknownTurn)
  assert decisions.decide_complete(request, unclaimed(domain.Running))
    == refuse(domain.NotClaimed)
  assert decisions.decide_complete(
      request,
      claimed(domain.Running, decisions.Live),
    )
    == decisions.CompleteWrite
  assert decisions.decide_complete(
      request,
      claimed(domain.Running, decisions.Expired),
    )
    == refuse(domain.ClaimLost)
  // After the end the lease does not matter.
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert decisions.decide_complete(request, claimed(done, lease))
    == decisions.CompleteReplay
  assert decisions.decide_complete(
      complete(2, "other", "draft"),
      claimed(done, lease),
    )
    == refuse(domain.TurnFinished)
  assert decisions.decide_complete(
      complete(2, "answer", "other"),
      claimed(done, lease),
    )
    == refuse(domain.TurnFinished)
  assert decisions.decide_complete(request, claimed(failed, lease))
    == refuse(domain.TurnFinished)
}

pub fn fail_decisions_test() -> Nil {
  let request = fail(2, "engine_crashed")
  let refuse = decisions.FailRefuse
  assert decisions.decide_fail(request, None) == refuse(domain.UnknownTurn)
  assert decisions.decide_fail(request, unclaimed(domain.Running))
    == refuse(domain.NotClaimed)
  // Such turns are left from the time when an unclaimed turn could fail.
  assert decisions.decide_fail(request, unclaimed(failed))
    == refuse(domain.NotClaimed)
  assert decisions.decide_fail(request, claimed(domain.Running, decisions.Live))
    == decisions.FailWrite
  assert decisions.decide_fail(
      request,
      claimed(domain.Running, decisions.Expired),
    )
    == refuse(domain.ClaimLost)
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert decisions.decide_fail(request, claimed(failed, lease))
    == decisions.FailReplay
  assert decisions.decide_fail(fail(2, "other"), claimed(failed, lease))
    == refuse(domain.TurnFinished)
  assert decisions.decide_fail(request, claimed(done, lease))
    == refuse(domain.TurnFinished)
}

pub fn renew_decisions_test() -> Nil {
  let refuse = decisions.RenewRefuse
  assert decisions.decide_renew(renew(2), None) == refuse(domain.UnknownTurn)
  assert decisions.decide_renew(renew(2), unclaimed(domain.Running))
    == refuse(domain.NotClaimed)
  assert decisions.decide_renew(
      renew(2),
      claimed(domain.Running, decisions.Live),
    )
    == decisions.RenewWrite
  assert decisions.decide_renew(
      renew(2),
      claimed(domain.Running, decisions.Expired),
    )
    == refuse(domain.ClaimLost)
  use state <- list.each([done, failed])
  assert decisions.decide_renew(renew(2), claimed(state, decisions.Live))
    == refuse(domain.TurnFinished)
}

/// Also with the content of the stored end: it belongs to another claim.
pub fn another_number_has_lost_the_claim_in_every_state_test() -> Nil {
  use number <- list.each([1, 3])
  use state <- list.each([
    domain.Running,
    domain.Stopping,
    domain.Stopped,
    done,
    failed,
  ])
  use lease <- list.each([decisions.Live, decisions.Expired])
  let turn = claimed(state, lease)
  assert decisions.decide_complete(complete(number, "answer", "draft"), turn)
    == decisions.CompleteRefuse(domain.ClaimLost)
  assert decisions.decide_fail(fail(number, "engine_crashed"), turn)
    == decisions.FailRefuse(domain.ClaimLost)
  assert decisions.decide_renew(renew(number), turn)
    == decisions.RenewRefuse(domain.ClaimLost)
}

pub fn impossible_claims_are_defects_test() -> Nil {
  let read = fn(claim_key, claim_number) {
    decisions.content(
      turn_id: "t-1",
      session_id: "s-1",
      question: "why?",
      state_text: "running",
      claim_key:,
      claim_number:,
      lease: decisions.Expired,
      interruption: decisions.TooLate,
      stop: stored_state.NotRequested,
      failure_code: None,
      answer: None,
      private_draft: None,
    )
  }
  assert read(None, 0) == Ok(content(domain.Running, None))
  assert read(Some("k"), 1)
    == Ok(content(
      domain.Running,
      Some(Current("k", 1, decisions.Expired, decisions.TooLate)),
    ))
  let assert Error(_) = read(None, 1)
  let assert Error(_) = read(Some("k"), 0)
  Nil
}
