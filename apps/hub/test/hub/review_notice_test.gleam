import gleam/list
import gleam/option.{None, Some}
import hub/team_board/review_notice
import tasks

pub fn each_review_stop_of_the_hub_has_its_code_test() -> Nil {
  list.each(
    [
      #("review: deadline reached", "review_deadline"),
      #("review: budget exhausted", "review_budget"),
      #("review: starter no longer authorized", "review_unauthorized"),
      #("review: attempt limit reached", "review_attempt_limit"),
      #("review: repeated failure", "review_repeated_failure"),
      #("review: missing agent submission", "review_missing_agent_submission"),
      #("review: missing submission", "review_missing_submission"),
      #("review: agent quarantined", "review_agent_quarantined"),
      #(
        "review: another agent owns the review conversation",
        "review_conversation_owned",
      ),
      #("review: missing configured reviewer", "review_missing_reviewer"),
      #("review: missing or invalid review evidence", "review_invalid_evidence"),
      #("review: missing reviewer answer", "review_missing_answer"),
      #("review: missing reviewer turn", "review_missing_reviewer_turn"),
      #("review: missing verification opening", "review_missing_verification"),
      #("review: missing worker evidence", "review_missing_evidence"),
      #("review: missing worker turn", "review_missing_worker_turn"),
      #("review: review conversation already used", "review_conversation_used"),
      #("review: review model unavailable", "review_model_unavailable"),
      #("review: review stopped", "review_stopped"),
      #("review: reviewer turn failed", "review_reviewer_failed"),
      #("review: reviewer unavailable", "review_reviewer_unavailable"),
      #("review: stale or missing change pin", "review_stale_pin"),
      #("review: stale or missing submission revision", "review_stale_revision"),
      #("review: submission too long for review", "review_too_long"),
      #("review: worker cannot review itself", "review_self"),
      #(
        "review: Choose a model for this card before starting it.",
        "review_model_not_selected",
      ),
    ],
    fn(pair) {
      assert review_notice.of(pair.0) == Some(tasks.ReviewNotice(pair.1))
    },
  )
  assert review_notice.of("goal: the deadline has passed") == None
}
