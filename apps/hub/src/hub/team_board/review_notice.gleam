//// The codes of the stops of an agent review. Only give this text that the hub
//// wrote itself: a limit it computed or the stored stop of a review. Words of a
//// person or an agent never come here.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import task_assignments.{type Attempted, type Review, Review}
import tasks

pub fn of(reason: String) -> Option(tasks.SystemNotice) {
  option.map(code(reason), tasks.HubNotice)
}

fn code(reason: String) -> Option(String) {
  case reason {
    "review: deadline reached" -> Some("review_deadline")
    "review: budget exhausted" -> Some("review_budget")
    "review: starter no longer authorized" -> Some("review_unauthorized")
    "review: attempt limit reached" -> Some("review_attempt_limit")
    "review: repeated failure" -> Some("review_repeated_failure")
    "review: missing agent submission" ->
      Some("review_missing_agent_submission")
    "review: missing submission" -> Some("review_missing_submission")
    "review: agent quarantined" -> Some("review_agent_quarantined")
    "review: another agent owns the review conversation" ->
      Some("review_conversation_owned")
    "review: missing configured reviewer" -> Some("review_missing_reviewer")
    "review: missing or invalid review evidence" ->
      Some("review_invalid_evidence")
    "review: missing reviewer answer" -> Some("review_missing_answer")
    "review: missing reviewer turn" -> Some("review_missing_reviewer_turn")
    "review: missing verification opening" ->
      Some("review_missing_verification")
    "review: missing worker evidence" -> Some("review_missing_evidence")
    "review: missing worker turn" -> Some("review_missing_worker_turn")
    "review: review conversation already used" ->
      Some("review_conversation_used")
    "review: review model unavailable" -> Some("review_model_unavailable")
    "review: review stopped" -> Some("review_stopped")
    "review: reviewer turn failed" -> Some("review_reviewer_failed")
    "review: reviewer unavailable" -> Some("review_reviewer_unavailable")
    "review: stale or missing change pin" -> Some("review_stale_pin")
    "review: stale or missing submission revision" ->
      Some("review_stale_revision")
    "review: submission too long for review" -> Some("review_too_long")
    "review: worker cannot review itself" -> Some("review_self")
    "review: Choose a model for this card before starting it." ->
      Some("review_model_not_selected")
    _ -> None
  }
}

/// Whether the review ended without anybody judging the result, also because its
/// money or its time was over, and no rule speaks against it. The finished work
/// goes to a person.
pub fn unjudged(reason: String) -> Bool {
  case code(reason) {
    Some("review_budget")
    | Some("review_deadline")
    | Some("review_reviewer_failed")
    | Some("review_reviewer_unavailable")
    | Some("review_model_unavailable")
    | Some("review_stopped")
    | Some("review_missing_answer")
    | Some("review_missing_reviewer_turn")
    | Some("review_invalid_evidence") -> True
    Some(_) | None -> False
  }
}

/// The stop ends the note of the current attempt, as programs already read it.
pub fn appended(
  attempts: List(Attempted),
  review: Option(Review),
  revision: Int,
) -> List(Attempted) {
  case review {
    Some(Review(stopped: Some(reason), ..)) ->
      list.map(attempts, fn(attempt) {
        case attempt.claim_no == revision {
          True -> {
            let note =
              option.map(attempt.note, fn(text) { text <> "\n" })
              |> option.unwrap("")
            task_assignments.Attempted(..attempt, note: Some(note <> reason))
          }
          False -> attempt
        }
      })
    None | Some(Review(stopped: None, ..)) -> attempts
  }
}

pub fn encode(reason: String) -> Json {
  json.object([
    #("note", json.string(reason)),
    #("code", json.nullable(code(reason), json.string)),
  ])
}

/// Names the part of that note the hub appended, apart from the written part.
pub fn field(
  review: Option(Review),
  claim_no: Int,
  revision: Int,
) -> List(#(String, Json)) {
  case review {
    Some(Review(stopped: Some(reason), ..)) if claim_no == revision -> [
      #("review_stop", encode(reason)),
    ]
    Some(Review(stopped: Some(_), ..))
    | Some(Review(stopped: None, ..))
    | None -> []
  }
}
