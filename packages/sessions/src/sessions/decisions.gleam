//// What a turn allows, decided from its facts under its row lock. Pure: no
//// database, clock, network or process.

import gleam/option.{type Option, None, Some}
import gleam/result
import sessions/domain.{
  type Refusal, type State, Done, Failed, Running, Stopped, Stopping, Waiting,
}
import sessions/stored_state

/// The last claim of a turn.
pub type Current {
  Current(key: String, number: Int, lease: Lease, interruption: Interruption)
}

/// The end of the lease compared with the clock of the database.
pub type Lease {
  Live
  Expired
}

/// Whether the engine of a claim still has time to interrupt the turn.
pub type Interruption {
  InTime
  TooLate
}

/// Every fact of the turn that a decision needs, read under its lock.
pub type TurnContent {
  TurnContent(
    turn_id: String,
    session_id: String,
    question: String,
    state: State,
    claim: Option(Current),
  )
}

/// Why a stored row is no turn.
pub type ContentDefect {
  ImpossibleState(stored_state.Defect)
  /// Only one of the key and the number of the claim is there.
  ImpossibleClaim
}

/// For the log. It holds no text of a user.
pub fn content_defect_to_string(defect: ContentDefect) -> String {
  case defect {
    ImpossibleState(defect) -> stored_state.defect_to_string(defect)
    ImpossibleClaim -> "a claim needs a key and a number"
  }
}

/// The facts of a stored row, or the defect of an impossible one.
pub fn content(
  turn_id turn_id: String,
  session_id session_id: String,
  question question: String,
  state_text state_text: String,
  claim_key claim_key: Option(String),
  claim_number claim_number: Int,
  lease lease: Lease,
  interruption interruption: Interruption,
  stop stop: stored_state.Stop,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(TurnContent, ContentDefect) {
  use state <- result.try(
    stored_state.read(state_text, stop, failure_code, answer, private_draft)
    |> result.map_error(ImpossibleState),
  )
  use claim <- result.map(case claim_key {
    None if claim_number == 0 -> Ok(None)
    Some(key) if claim_number > 0 ->
      Ok(Some(Current(key:, number: claim_number, lease:, interruption:)))
    _ -> Error(ImpossibleClaim)
  })
  TurnContent(turn_id:, session_id:, question:, state:, claim:)
}

/// Whether to write a new turn, answer with the one that is there, or refuse.
pub type OpenDecision {
  OpenWrite
  OpenReplay(turn_id: String)
  OpenRefuse(Refusal)
}

/// `same_message` is the turn of this message, `same_turn` the turn with this
/// id, if either exists.
pub fn decide_open(
  same_message: Option(String),
  same_turn: Option(#(String, Int)),
) -> OpenDecision {
  case same_message {
    Some(turn_id) -> OpenReplay(turn_id)
    None ->
      case same_turn {
        Some(_) -> OpenRefuse(domain.TurnIdReused)
        None -> OpenWrite
      }
  }
}

/// Whether a claim starts, is repeated, or finds nothing.
pub type ClaimDecision {
  /// Start a new lease under this number.
  ClaimWrite(
    turn_id: String,
    session_id: String,
    question: String,
    claim_number: Int,
  )
  ClaimNothing
  ClaimReplay(
    turn_id: String,
    session_id: String,
    question: String,
    claim_number: Int,
  )
  ClaimRefuse(Refusal)
}

/// `claimed` is the turn of this claim key, `waiting` the oldest turn that no
/// engine holds, if either exists.
pub fn decide_claim(
  claimed: Option(TurnContent),
  waiting: Option(TurnContent),
) -> ClaimDecision {
  case claimed, waiting {
    Some(turn), _ -> claim_again(turn)
    None, Some(turn) if turn.state != Running -> ClaimNothing
    None, Some(turn) ->
      ClaimWrite(
        turn_id: turn.turn_id,
        session_id: turn.session_id,
        question: turn.question,
        claim_number: next_number(turn.claim),
      )
    None, None -> ClaimNothing
  }
}

/// The claim key came again: the answer is the same while its claim is live.
fn claim_again(turn: TurnContent) -> ClaimDecision {
  case turn.claim {
    Some(claim) if turn.state == Running && claim.lease == Live ->
      ClaimReplay(
        turn_id: turn.turn_id,
        session_id: turn.session_id,
        question: turn.question,
        claim_number: claim.number,
      )
    Some(Current(..)) | None -> ClaimRefuse(domain.ClaimFinished)
  }
}

fn next_number(claim: Option(Current)) -> Int {
  case claim {
    Some(claim) -> claim.number + 1
    None -> 1
  }
}

/// What the claim with a number may still do.
pub type Standing {
  /// It holds the running turn and may write.
  Holding
  /// The turn ended under this claim. Only a repeat of that end is answered.
  Ended(State)
}

/// Whether this number holds the claim. An expired lease is lost, even when
/// nobody took the turn over yet. After Stop nothing is written, whatever the
/// lease.
pub fn standing(
  content: Option(TurnContent),
  claim_number: Int,
) -> Result(Standing, Refusal) {
  case content {
    None -> Error(domain.UnknownTurn)
    Some(TurnContent(claim: None, ..)) -> Error(domain.NotClaimed)
    Some(TurnContent(claim: Some(claim), ..)) if claim.number != claim_number ->
      Error(domain.ClaimLost)
    Some(TurnContent(state:, claim: Some(claim), ..)) ->
      case state {
        Stopping | Stopped ->
          case claim.interruption {
            InTime -> Error(domain.TurnStopped)
            TooLate -> Error(domain.ClaimLost)
          }
        Running ->
          case claim.lease {
            Live -> Ok(Holding)
            Expired -> Error(domain.ClaimLost)
          }
        Waiting | Done(..) | Failed(..) -> Ok(Ended(state))
      }
  }
}

/// Whether to store the answer, or only to repeat the outcome.
pub type CompleteDecision {
  CompleteWrite
  CompleteReplay
  CompleteRefuse(Refusal)
}

/// A repeat has to bring the same answer and the same draft.
pub fn decide_complete(
  request: domain.Complete,
  content: Option(TurnContent),
) -> CompleteDecision {
  let #(_, claim_number, answer, private_draft) = domain.complete_parts(request)
  case standing(content, claim_number) {
    Error(refusal) -> CompleteRefuse(refusal)
    Ok(Holding) -> CompleteWrite
    Ok(Ended(state)) if state == Done(answer:, private_draft:) -> CompleteReplay
    Ok(Ended(_)) -> CompleteRefuse(domain.TurnFinished)
  }
}

/// Whether to store the failure, or only to repeat the outcome.
pub type FailDecision {
  FailWrite
  FailReplay
  FailRefuse(Refusal)
}

/// A repeat has to bring the same code.
pub fn decide_fail(
  request: domain.Fail,
  content: Option(TurnContent),
) -> FailDecision {
  let #(_, claim_number, code) = domain.fail_parts(request)
  case standing(content, claim_number) {
    Error(refusal) -> FailRefuse(refusal)
    Ok(Holding) -> FailWrite
    Ok(Ended(state)) if state == Failed(code:) -> FailReplay
    Ok(Ended(_)) -> FailRefuse(domain.TurnFinished)
  }
}

/// There is no replay: a renewal may be written any number of times.
pub type RenewDecision {
  RenewWrite
  RenewRefuse(Refusal)
}

/// Only a live claim of a turn that has not ended is extended.
pub fn decide_renew(
  request: domain.Renew,
  content: Option(TurnContent),
) -> RenewDecision {
  let #(_, claim_number, _) = domain.renew_parts(request)
  case standing(content, claim_number) {
    Error(refusal) -> RenewRefuse(refusal)
    Ok(Holding) -> RenewWrite
    Ok(Ended(_)) -> RenewRefuse(domain.TurnFinished)
  }
}

/// What a wish to stop means for the turn as it is now.
pub type StopDecision {
  /// An engine holds the turn: store the wish for it.
  StopAsk
  /// Nobody holds the turn: end it.
  StopNow
  StopReplay(domain.StopOutcome)
  StopRefuse(Refusal)
}

/// The turn has to belong to the session that the person named.
pub fn decide_stop(
  request: domain.Stop,
  content: Option(TurnContent),
) -> StopDecision {
  let #(session_id, _) = domain.stop_parts(request)
  case content {
    Some(turn) if turn.session_id == session_id ->
      case turn.state, is_held(turn) {
        Running, True | Waiting, True -> StopAsk
        Stopping, True -> StopReplay(domain.StopAsked)
        Running, False | Waiting, False | Stopping, False -> StopNow
        Stopped, _ -> StopReplay(domain.StoppedNow)
        Done(..), _ | Failed(..), _ -> StopRefuse(domain.TurnFinished)
      }
    _ -> StopRefuse(domain.UnknownTurn)
  }
}

fn is_held(turn: TurnContent) -> Bool {
  case turn.claim {
    Some(claim) -> claim.lease == Live
    None -> False
  }
}

/// Whether the end of the turn is new, was written before, or is refused.
pub type ConfirmDecision {
  ConfirmWrite
  ConfirmReplay
  ConfirmRefuse(Refusal)
}

/// The engine says that it stopped, so the end of its lease does not matter.
pub fn decide_confirm(
  request: domain.Confirm,
  content: Option(TurnContent),
) -> ConfirmDecision {
  let #(_, claim_number) = domain.confirm_parts(request)
  case content {
    None -> ConfirmRefuse(domain.UnknownTurn)
    Some(TurnContent(claim: None, ..)) -> ConfirmRefuse(domain.NotClaimed)
    Some(TurnContent(claim: Some(claim), ..)) if claim.number != claim_number ->
      ConfirmRefuse(domain.ClaimLost)
    Some(TurnContent(state:, ..)) ->
      case state {
        Stopping -> ConfirmWrite
        Stopped -> ConfirmReplay
        Running | Waiting -> ConfirmRefuse(domain.StopNotRequested)
        Done(..) | Failed(..) -> ConfirmRefuse(domain.TurnFinished)
      }
  }
}

/// Whether the hub ends the turn itself: a person asked to stop, and the engine
/// that had to do it is silent.
pub fn closes(content: Option(TurnContent)) -> Bool {
  case content {
    Some(turn) -> turn.state == Stopping && !is_held(turn)
    None -> False
  }
}
