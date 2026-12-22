//// What a turn allows, decided from its facts under its row lock. Pure: no
//// database, clock, network or process.

import gleam/option.{type Option, None, Some}
import gleam/result
import sessions/domain.{type Refusal, type State, Done, Failed, Running}

/// The last claim of a turn. `live` is the clock of the database compared with
/// the end of the lease.
pub type Current {
  Current(key: String, number: Int, live: Bool)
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

/// The facts of a stored row, or the defect of an impossible one.
pub fn content(
  turn_id turn_id: String,
  session_id session_id: String,
  question question: String,
  state_text state_text: String,
  claim_key claim_key: Option(String),
  claim_number claim_number: Int,
  lease_live live: Bool,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(TurnContent, String) {
  use state <- result.try(domain.state(
    state_text,
    failure_code,
    answer,
    private_draft,
  ))
  use claim <- result.map(case claim_key {
    None if claim_number == 0 -> Ok(None)
    Some(key) if claim_number > 0 ->
      Ok(Some(Current(key:, number: claim_number, live:)))
    _ -> Error("a claim needs a key and a number")
  })
  TurnContent(turn_id:, session_id:, question:, state:, claim:)
}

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
    Some(TurnContent(state: Done(..), ..)), _
    | Some(TurnContent(state: Failed(..), ..)), _
    -> ClaimRefuse(domain.ClaimFinished)
    Some(TurnContent(
      turn_id:,
      session_id:,
      question:,
      claim: Some(Current(number:, live: True, ..)),
      ..,
    )),
      _
    -> ClaimReplay(turn_id:, session_id:, question:, claim_number: number)
    Some(turn), _ | None, Some(turn) ->
      ClaimWrite(
        turn_id: turn.turn_id,
        session_id: turn.session_id,
        question: turn.question,
        claim_number: next_number(turn.claim),
      )
    None, None -> ClaimNothing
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
/// nobody took the turn over yet.
pub fn standing(
  content: Option(TurnContent),
  claim_number: Int,
) -> Result(Standing, Refusal) {
  case content {
    None -> Error(domain.UnknownTurn)
    Some(TurnContent(claim: None, ..)) -> Error(domain.NotClaimed)
    Some(TurnContent(claim: Some(claim), ..)) if claim.number != claim_number ->
      Error(domain.ClaimLost)
    Some(TurnContent(state: Running, claim: Some(claim), ..)) ->
      case claim.live {
        True -> Ok(Holding)
        False -> Error(domain.ClaimLost)
      }
    Some(TurnContent(state:, ..)) -> Ok(Ended(state))
  }
}

pub type CompleteDecision {
  CompleteWrite
  CompleteReplay
  CompleteRefuse(Refusal)
}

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

pub type FailDecision {
  FailWrite
  FailReplay
  FailRefuse(Refusal)
}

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

pub type RenewDecision {
  RenewWrite
  RenewRefuse(Refusal)
}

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
