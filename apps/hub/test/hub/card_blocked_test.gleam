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
import tasks

const answer = "{\"text\":\"I moved 3 of 40 files.\"}"

fn give_up(world: board.World, turn: Turn, reason: String) -> String {
  let arguments = json.object([#("reason", json.string(reason))])
  support.call(world.context, turn, turn.token, "send", "give-up", [
    #("call_id", json.string("give-up")),
    #("tool", json.string("card_blocked")),
    #("arguments", json.string(json.to_string(arguments))),
  ])
  |> send_support.content
}

pub fn a_card_of_a_team_that_the_agent_gave_up_is_blocked_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Move")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  assert give_up(world, turn, "  ") == "Not kept: give a reason."
  assert string.contains(
    give_up(world, turn, "No access to the repository."),
    "will be blocked",
  )
  // The card waits for the end of the turn: the agent may still report.
  assert board.status(world, id) == "running"
  board.complete(world, turn, answer)
  settle.pass(world.context)
  assert board.status(world, id) == "blocked"
  assert string.contains(board.read(world, id), "No access to the repository.")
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
  let _ = give_up(world, turn, "Заблокировано: нет доступа")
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
  let #(_, claim) = support.open_and_claim(world.context, session)
  assert !string.contains(claim, "card_blocked")
}
