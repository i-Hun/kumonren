import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/context
import hub/delegation_support as turns
import hub/question_support
import hub/send_support
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import people
import sessions
import task_assignments
import task_comments
import task_personal
import tasks

fn hand_off(world: board.World) -> #(String, String, support.Turn) {
  let origin = support.fresh("origin")
  let chat = support.claimed(world.context, origin)
  let title = support.fresh("investigate")
  let assert #(200, made) =
    support.call(world.context, chat, chat.token, "tasks", "create", [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
    ])
  let id = board.text(made, ["task", "id"])
  let owner = "person/" <> people.local_user.id
  let assert Ok(card) = tasks.get(world.context.tasks, owner, id)
  assert card.assignee == Some("agent")
  board.complete(world, chat, "Created")
  due.pass(world.context)
  let #(turn, claim) = turns.take(world.context, title)
  assert board.text(claim, ["sandbox", "home"]) == "card"
  #(origin, id, turn)
}

pub fn recovery_stops_only_the_cancelled_opening_after_a_crash_test() -> Nil {
  use world <- board.with_world
  let #(_, id, turn) = hand_off(world)
  let ctx = world.context
  let owner = "person/" <> people.local_user.id
  let other = support.claimed(ctx, support.fresh("other"))
  // Crash after the card commit, before the request can stop its session.
  assert tasks.cancel(ctx.tasks, owner, id) == Ok(tasks.Applied)
  assert sessions.read_turn(world.database, turn.id) == Ok(sessions.Running)
  settle.pass(ctx)
  assert sessions.read_turn(world.database, turn.id) == Ok(sessions.Stopping)
  let assert Ok(_) = sessions.confirm_stop(ctx.turns, turn.id, 1)
  settle.pass(ctx)
  assert sessions.read_turn(world.database, turn.id) == Ok(sessions.Stopped)
  assert sessions.read_turn(world.database, other.id) == Ok(sessions.Running)
  board.complete(world, other, "Unrelated")
}

pub fn recovery_leaves_a_later_message_in_the_same_conversation_alone_test() -> Nil {
  use world <- board.with_world
  let #(_, id, turn) = hand_off(world)
  let ctx = world.context
  let person = people.local_user.id
  let assert Ok(task_personal.Bound(session, opening)) =
    task_personal.opening(world.database, "person/" <> person, id, 1)
  assert opening == turn.id
  board.complete(world, turn, "Finished before cancellation")
  let marker = support.fresh("followup")
  let assert Ok(_) = ctx.accept_message(session, marker, marker, person)
  let #(later, _) = turns.take(ctx, marker)
  assert tasks.cancel(ctx.tasks, "person/" <> person, id) == Ok(tasks.Applied)
  settle.pass(ctx)
  assert sessions.read_turn(world.database, later.id) == Ok(sessions.Running)
  board.complete(world, later, "Private answer")
}

pub fn a_block_reaches_only_the_origin_after_it_ended_and_only_once_test() -> Nil {
  use world <- board.with_world
  let #(origin, id, turn) = hand_off(world)
  let owner = "person/" <> people.local_user.id
  board.complete(world, turn, "{\"text\":\"Blocked: missing invoice\"}")
  let offline =
    context.Context(..world.context, accept_with_choice: fn(_, _, _, _, _) {
      Error(sessions.TryAgain)
    })
  settle.pass(offline)
  let assert Ok(blocked) = tasks.get(world.context.tasks, owner, id)
  assert blocked.status == tasks.Blocked
  let assert Ok([_]) = sessions.read_session(world.context.turns, origin)
  settle.pass(world.context)
  settle.pass(world.context)
  let assert Ok([_, message]) =
    sessions.read_session(world.context.turns, origin)
  assert string.contains(message.text, id)
  assert string.contains(message.text, "missing invoice")
  let assert Ok([attempt]) =
    task_assignments.attempts(world.context.tasks, owner, id)
  assert attempt.result == option.None
}

pub fn progress_is_a_comment_but_the_question_and_handoff_reach_chat_test() -> Nil {
  use world <- board.with_world
  let #(origin, id, turn) = hand_off(world)
  let ctx = world.context
  let owner = "person/" <> people.local_user.id
  let args =
    json.object([#("task", json.string(id)), #("text", json.string("Checking"))])
  let progress =
    support.call(ctx, turn, turn.token, "send", "post", [
      #("call_id", json.string("post")),
      #("tool", json.string("task_comment")),
      #("arguments", json.string(json.to_string(args))),
    ])
  assert send_support.content(progress) == "Comment posted."
  question_support.waits(ctx, turn, question_support.arguments)
  settle.pass(ctx)
  let assert Ok([_, message]) = sessions.read_session(ctx.turns, origin)
  assert string.contains(message.text, "Which month?")
  let assert Ok([progress, question]) =
    task_comments.list(world.database, owner, id)
  assert progress.author == "agent"
  let #(notification, _) = turns.take(ctx, "Which month?")
  board.complete(world, notification, "Waiting for the owner")
  let assert #(200, _) =
    board.post(world, "/api/v1/board/" <> id <> "/comments", "answer", [
      #("action", json.string("answer")),
      #("id", json.string(question.id)),
      #("text", json.string("December")),
    ])
  let assert Ok(card) = tasks.get(ctx.tasks, owner, id)
  let #(resumed, _) = turns.take(ctx, card.title)
  assert resumed.id == turn.id
  let _ = question_support.ask(ctx, resumed, "c1", question_support.arguments)
  turns.finish(ctx, resumed, "December summary")
  settle.pass(ctx)
  settle.pass(ctx)
  let assert Ok([_, _, handoff]) = sessions.read_session(ctx.turns, origin)
  assert string.contains(handoff.text, "December summary")
  assert string.contains(handoff.text, "review")
}

pub fn agent_words_equal_to_a_hub_notice_carry_no_code_test() -> Nil {
  blocked_with("{\"text\":\"Blocked: The agent needs input.\"}", option.None)
}

pub fn a_block_without_a_reason_is_marked_as_the_hubs_notice_test() -> Nil {
  blocked_with(
    "{\"text\":\"Blocked:\"}",
    option.Some(tasks.notice_code(tasks.AgentNeedsInput)),
  )
}

fn blocked_with(answer: String, code: option.Option(String)) -> Nil {
  use world <- board.with_world
  let #(_, id, turn) = hand_off(world)
  let owner = "person/" <> people.local_user.id
  board.complete(world, turn, answer)
  settle.pass(world.context)
  let assert Ok(task) = tasks.get(world.context.tasks, owner, id)
  let assert option.Some(block) = task.block
  let assert Ok([attempt]) =
    task_assignments.attempts(world.context.tasks, owner, id)
  assert block.note == "The agent needs input."
  assert block.code == code
  assert attempt.note == option.Some(block.note)
  assert attempt.note_code == code
}
