//// What Stop changes in the decisions about a turn, without a database.

import gleam/list
import gleam/option.{type Option, None, Some}
import sessions/decisions.{Current, TurnContent}
import sessions/domain

const done = domain.Done(answer: "answer", private_draft: "draft")

const failed = domain.Failed(code: "engine_crashed")

fn turn(
  state: domain.State,
  claim: Option(decisions.Current),
) -> Option(decisions.TurnContent) {
  Some(TurnContent(
    turn_id: "t-1",
    session_id: "s-1",
    question: "why?",
    state:,
    claim:,
  ))
}

fn claimed(
  state: domain.State,
  lease: decisions.Lease,
) -> Option(decisions.TurnContent) {
  turn(
    state,
    Some(Current(
      key: "worker-2",
      number: 2,
      lease:,
      interruption: decisions.InTime,
    )),
  )
}

fn stop(session_id: String) -> domain.Stop {
  let assert Ok(request) = domain.stop(session_id, "t-1")
  request
}

fn confirm(claim_number: Int) -> domain.Confirm {
  let assert Ok(request) = domain.confirm("t-1", claim_number)
  request
}

/// The refusal names the person, not the lease, also when the lease is over.
pub fn after_stop_the_engine_may_write_nothing_test() -> Nil {
  let assert Ok(complete) = domain.complete("t-1", 2, "answer", "draft")
  let assert Ok(fail) = domain.fail("t-1", 2, "engine_crashed")
  let assert Ok(renew) = domain.renew("t-1", 2, 60)
  use state <- list.each([domain.Stopping, domain.Stopped])
  use lease <- list.each([decisions.Live, decisions.Expired])
  let content = claimed(state, lease)
  assert decisions.standing(content, 2) == Error(domain.TurnStopped)
  assert decisions.decide_complete(complete, content)
    == decisions.CompleteRefuse(domain.TurnStopped)
  assert decisions.decide_fail(fail, content)
    == decisions.FailRefuse(domain.TurnStopped)
  assert decisions.decide_renew(renew, content)
    == decisions.RenewRefuse(domain.TurnStopped)
}

pub fn an_engine_without_the_claim_is_not_told_about_stop_test() -> Nil {
  assert decisions.standing(turn(domain.Stopped, None), 2)
    == Error(domain.NotClaimed)
  assert decisions.standing(claimed(domain.Stopping, decisions.Live), 1)
    == Error(domain.ClaimLost)
}

pub fn stop_waits_only_for_a_live_engine_test() -> Nil {
  let decide = fn(content) { decisions.decide_stop(stop("s-1"), content) }
  assert decide(claimed(domain.Running, decisions.Live)) == decisions.StopAsk
  assert decide(claimed(domain.Stopping, decisions.Live))
    == decisions.StopReplay(domain.StopAsked)
  use state <- list.each([domain.Running, domain.Stopping])
  assert decide(claimed(state, decisions.Expired)) == decisions.StopNow
  assert decide(turn(state, None)) == decisions.StopNow
}

pub fn stop_of_an_ended_turn_changes_nothing_test() -> Nil {
  let decide = fn(content) { decisions.decide_stop(stop("s-1"), content) }
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert decide(claimed(domain.Stopped, lease))
    == decisions.StopReplay(domain.StoppedNow)
  assert decide(claimed(done, lease))
    == decisions.StopRefuse(domain.TurnFinished)
  assert decide(claimed(failed, lease))
    == decisions.StopRefuse(domain.TurnFinished)
}

pub fn a_turn_of_another_session_is_unknown_test() -> Nil {
  let unknown = decisions.StopRefuse(domain.UnknownTurn)
  assert decisions.decide_stop(stop("s-1"), None) == unknown
  use state <- list.each([
    domain.Running,
    domain.Stopping,
    domain.Stopped,
    done,
    failed,
  ])
  assert decisions.decide_stop(stop("s-2"), claimed(state, decisions.Live))
    == unknown
}

pub fn the_engine_confirms_only_a_stop_of_its_own_claim_test() -> Nil {
  let refuse = decisions.ConfirmRefuse
  assert decisions.decide_confirm(confirm(2), None)
    == refuse(domain.UnknownTurn)
  assert decisions.decide_confirm(confirm(2), turn(domain.Running, None))
    == refuse(domain.NotClaimed)
  assert decisions.decide_confirm(confirm(2), turn(domain.Stopped, None))
    == refuse(domain.NotClaimed)
  // The engine says that it stopped, so its lease does not matter.
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert decisions.decide_confirm(confirm(2), claimed(domain.Stopping, lease))
    == decisions.ConfirmWrite
  assert decisions.decide_confirm(confirm(2), claimed(domain.Stopped, lease))
    == decisions.ConfirmReplay
  assert decisions.decide_confirm(confirm(2), claimed(domain.Running, lease))
    == refuse(domain.StopNotRequested)
  assert decisions.decide_confirm(confirm(2), claimed(done, lease))
    == refuse(domain.TurnFinished)
  assert decisions.decide_confirm(confirm(2), claimed(failed, lease))
    == refuse(domain.TurnFinished)
  use state <- list.each([
    domain.Running,
    domain.Stopping,
    domain.Stopped,
    done,
    failed,
  ])
  assert decisions.decide_confirm(confirm(1), claimed(state, lease))
    == refuse(domain.ClaimLost)
}

pub fn only_a_silent_engine_is_closed_for_test() -> Nil {
  assert decisions.closes(claimed(domain.Stopping, decisions.Expired))
  assert decisions.closes(turn(domain.Stopping, None))
  assert !decisions.closes(None)
  assert !decisions.closes(claimed(domain.Stopping, decisions.Live))
  use state <- list.each([domain.Running, domain.Stopped, done, failed])
  use lease <- list.each([decisions.Live, decisions.Expired])
  assert !decisions.closes(claimed(state, lease))
}
