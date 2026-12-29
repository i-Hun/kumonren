//// The HTTP answer to what a board refuses.

import gleam/string
import hub/reply
import hub/task_answer
import hub/team_board/shared.{type Problem}
import rights
import wisp.{type Response}

/// The answer to a problem of a board.
pub fn refused(problem: Problem) -> Response {
  case problem {
    shared.NotAssignee -> reply.problem("not_assignee", 403)
    shared.NoSandbox -> reply.problem("no_sandbox", 409)
    shared.ModelChanged -> reply.problem("task_model_changed", 409)
    shared.ConversationUsed -> reply.problem("task_conversation_used", 409)
    shared.Turn(refusal) -> reply.refuse(refusal)
    shared.Members(refusal) ->
      case refusal == rights.TryAgain {
        True -> reply.problem("try_again", 503)
        False -> reply.defect("rights: " <> string.inspect(refusal))
      }
    shared.Refused(refusal) -> task_answer.refused(refusal)
  }
}
