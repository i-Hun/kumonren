//// What the agent of the creating conversation decides for its person about a
//// result in review and about a rough idea.

import audit
import autonomy_store
import gleam/bool
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/card_acceptance
import hub/conversation_rule
import hub/personal_work.{type Call} as work
import hub/stuck_actions
import hub/task_answer.{type Problem, AskThePerson, Refused}
import hub/task_delivery
import hub/team_board/shared
import person_autonomy
import session_activity
import task_assignments
import tasks

fn written(body: String) -> Result(Nil, Problem) {
  use <- bool.guard(
    string.trim(body) == "",
    Error(Refused(tasks.Invalid("body"))),
  )
  Ok(Nil)
}

/// The latest input must have first-party provenance and belong to the live
/// turn. Its session and the exact review revision are already locked.
fn consent(
  call: Call,
  owner: String,
  id: String,
  claim_no: Int,
) -> Result(Nil, Problem) {
  use latest <- result.try(
    session_activity.latest_input(call.tx, call.grant.turn_id)
    |> result.map_error(task_delivery.failed)
    |> task_answer.refusable,
  )
  use <- bool.guard(
    !card_acceptance.requested(latest, owner, id, claim_no),
    Error(AskThePerson),
  )
  let unread = Refused(tasks.TryAgain)
  use chain <- result.try(
    conversation_rule.chain(call.tx, call.board, call.grant.session_id)
    |> result.replace_error(unread),
  )
  use held <- result.try(
    conversation_rule.holding(call.tx, chain) |> result.replace_error(unread),
  )
  use settings <- result.try(
    autonomy_store.settings(call.tx, person: owner)
    |> result.map_error(task_delivery.failed)
    |> task_answer.refusable,
  )
  case
    card_acceptance.by_default(option.map(held, fn(one) { one.mode }), settings)
  {
    True -> Ok(Nil)
    False -> Error(AskThePerson)
  }
}

pub fn accept(call: Call, owner: String, id: String) -> Result(Nil, Problem) {
  use Nil <- result.try(
    autonomy_store.lock(call.tx, person: owner)
    |> result.map_error(task_delivery.failed)
    |> task_answer.refusable,
  )
  use _ <- result.try(work.lock_progress(call, id))
  use #(_, review) <- result.try(
    stuck_actions.accepting(call, owner, id, consent(call, owner, id, _)),
  )
  use _ <- result.try(
    tasks.accept(call.store, call.board, id, review.claim_no)
    |> task_answer.refusable,
  )
  stuck_actions.record(call, id, "accept")
}

pub fn send_back(
  call: Call,
  owner: String,
  id: String,
  note: String,
) -> Result(Nil, Problem) {
  use _ <- result.try(written(note))
  use _ <- result.try(work.lock_progress(call, id))
  use #(task, review) <- result.try(stuck_actions.gate(
    call,
    owner,
    id,
    person_autonomy.Review,
  ))
  // Rework is a new attempt, as a restart of a blocked card is.
  use _ <- result.try(stuck_actions.bounded(call, task))
  use _ <- result.try(
    tasks.send_back(call.store, call.board, id, review.claim_no, Some(note))
    |> task_answer.refusable,
  )
  stuck_actions.record(call, id, "send_back")
}

/// The idea, which the agent has written out, becomes a card of the agent.
pub fn start_idea(
  call: Call,
  owner: String,
  id: String,
) -> Result(Nil, Problem) {
  use _ <- result.try(work.lock_progress(call, id))
  use #(task, _) <- result.try(stuck_actions.gate(
    call,
    owner,
    id,
    person_autonomy.Idea,
  ))
  use _ <- result.try(written(task.body))
  let board = shared.personal(call.context, owner, audit.Engine)
  use _ <- result.try(
    task_assignments.assign_if_current(
      call.store,
      call.board,
      task,
      task.assignment_no,
      Some(shared.agent),
      shared.acceptance(board, Some(shared.agent)),
    )
    |> task_answer.refusable,
  )
  stuck_actions.record(call, id, "idea")
}
