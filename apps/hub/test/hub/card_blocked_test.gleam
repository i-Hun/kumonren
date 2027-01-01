//// An agent that cannot finish its card says so with `card_blocked`, and the
//// card is blocked with its reason, not done.

import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/delegation_support as turns
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import people
import task_endings
import tasks

const answer = "{\"text\":\"I moved 3 of 40 files.\"}"

fn declare(
  world: board.World,
  turn: Turn,
  call_id: String,
  reason: String,
) -> #(Int, String) {
  let arguments = json.object([#("reason", json.string(reason))])
  support.call(world.context, turn, turn.token, "send", call_id, [
    #("call_id", json.string(call_id)),
    #("tool", json.string("card_blocked")),
    #("arguments", json.string(json.to_string(arguments))),
  ])
}

pub fn the_first_block_declaration_survives_later_calls_and_replay_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Move")
  let id = board.added(world, title, "agent")
  let child = board.added(world, support.fresh("Use moved files"), "agent")
  let waits = [#("waits_for", json.array([id], json.string))]
  let assert #(200, _) = board.act(world, child, "link", waits)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  assert send_support.content(declare(world, turn, "empty", "  "))
    == "Not kept: give a reason."

  let reason = "No access to the repository."
  let first = declare(world, turn, "first", reason)
  let later = declare(world, turn, "later", "The repository is too large.")
  let owner = "team/" <> world.team
  let after_later =
    task_endings.declared_block(world.database, owner, id, turn.id)
  let replay = declare(world, turn, "first", reason)

  assert string.contains(send_support.content(first), "will be blocked")
  assert string.contains(send_support.content(later), "will be blocked")
  assert string.contains(send_support.content(replay), "will be blocked")
  assert after_later == Ok(Some(reason))
  // The card waits for the end of the turn: the agent may still report.
  assert board.status(world, id) == "running"
  board.complete(world, turn, answer)
  settle.pass(world.context)
  let assert Ok(card) = tasks.get(world.context.tasks, owner, id)
  assert card.status == tasks.Blocked
  let assert Some(block) = card.block
  assert block.note == reason
  assert board.status(world, child) == "todo"
}

pub fn a_personal_card_that_the_agent_gave_up_is_blocked_test() -> Nil {
  use world <- board.with_world
  let chat = support.claimed(world.context, support.fresh("origin"))
  let title = support.fresh("move")
  let assert #(200, made) =
    support.call(world.context, chat, chat.token, "tasks", "create", [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
    ])
  let id = board.text(made, ["task", "id"])
  let owner = "person/" <> people.local_user.id
  board.complete(world, chat, "Created")
  due.pass(world.context)
  let #(turn, claim) = turns.take(world.context, title)
  assert string.contains(claim, "card_blocked")
  let assert #(200, _) =
    declare(world, turn, "give-up", "Заблокировано: нет доступа")
  board.complete(world, turn, answer)
  settle.pass(world.context)
  let assert Ok(card) = tasks.get(world.context.tasks, owner, id)
  assert card.status == tasks.Blocked
  let assert Some(block) = card.block
  assert block.note == "Заблокировано: нет доступа"
}

pub fn a_chat_that_runs_no_card_is_not_offered_the_tool_test() -> Nil {
  use world <- board.with_world
  let session = support.fresh("chat")
  let #(claim_key, claim) = support.open_and_claim(world.context, session)
  assert !string.contains(claim, "card_blocked")
  let turn =
    support.Turn(
      id: support.text_of(claim, "turn_id"),
      token: support.text_of(claim, "token"),
      claim_key:,
    )
  assert declare(world, turn, "no-card", "Nothing to block.")
    == #(403, "{\"error\":\"tool_denied\"}")
}
