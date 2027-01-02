//// An agent that cannot finish its card says so with `card_blocked`, and the
//// card is blocked with its reason, not done.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/delegation_support as turns
import hub/goal_support as goal
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/due
import hub/team_board/settle
import hub/team_board/shared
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

pub fn the_result_precheck_reads_only_the_live_cards_exact_turn_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  let assert #(200, claim) = support.claim(world.context, turn.claim_key)
  assert_checked_claim(claim, has_block_tool: True)
  let before = precheck(world, turn)
  let assert #(200, _) = declare(world, turn, "no-access", "No access")
  let owner = "team/" <> world.team
  assert task_endings.declared_block(world.database, owner, id, turn.id)
    == Ok(Some("No access"))
  assert precheck(world, turn) == #(200, "{\"blocked\":true}")
  assert before == #(200, "{\"blocked\":false}")

  let #(_, other_criterion) = goal.started(world, [goal.command()])
  let #(other, _) = goal.take(world, other_criterion)
  assert precheck(world, other) == #(200, "{\"blocked\":false}")
  goal.finish(world, other, "Done", goal.exited(0, "green"))

  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "release", "release", [])
  let #(reclaimed, _) = goal.take(world, criterion)
  assert reclaimed.id == turn.id
  assert precheck(world, turn) == #(409, "{\"error\":\"claim_lost\"}")
  assert precheck(world, reclaimed) == #(200, "{\"blocked\":true}")
  goal.finish(world, reclaimed, "Done with what I could do", [])
  goal.pass(world)
  assert board.status(world, id) == "blocked"

  let assert #(200, _) =
    board.act(world, id, "unblock", board.at(board.revision(world, id)))
  let assert #(200, _) =
    board.act(world, id, "start", board.at(board.revision(world, id)))
  let #(next, _) = goal.take(world, criterion)
  assert next.id != turn.id
  assert precheck(world, next) == #(200, "{\"blocked\":false}")
  goal.finish(world, next, "Done", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "review"

  let followup = support.fresh("Not the goal opening")
  board.say(
    world,
    shared.conversation_name(board.revision(world, id), id),
    followup,
  )
  let #(later, _) = goal.take(world, followup)
  assert precheck(world, later) == #(409, "{\"error\":\"stale_claim\"}")
  board.complete(world, later, answer)
}

pub fn a_reclaimed_goal_keeps_the_block_after_only_the_card_lease_expires_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(first, _) = goal.take(world, criterion)
  let declaration = declare(world, first, "give-up", "No access")
  assert string.contains(send_support.content(declaration), "will be blocked")

  let #(other_id, other_criterion) = goal.started(world, [goal.command()])
  let #(other, _) = goal.take(world, other_criterion)
  let owner = "team/" <> world.team
  // Shorten the card leases, not the two engine claims.
  let assert Ok(_) = tasks.heartbeat(world.context.tasks, owner, id, 1, 1)
  let assert Ok(_) = tasks.heartbeat(world.context.tasks, owner, other_id, 1, 1)
  process.sleep(1100)
  let assert #(200, _) =
    support.call(world.context, first, first.token, "release", "release", [])

  let #(reclaimed, claim) = turns.take(world.context, criterion)
  assert reclaimed.id == first.id
  assert_checked_claim(claim, has_block_tool: False)
  assert precheck(world, reclaimed) == #(200, "{\"blocked\":true}")
  assert declare(world, reclaimed, "late", "Another reason")
    == #(403, "{\"error\":\"tool_denied\"}")
  assert precheck(world, first) == #(409, "{\"error\":\"claim_lost\"}")
  assert precheck(world, other) == #(409, "{\"error\":\"stale_claim\"}")
  assert task_endings.declared_block(world.database, owner, id, first.id)
    == Ok(Some("No access"))
  goal.finish(world, reclaimed, "I could not finish", [])
  goal.finish(world, other, "I could not finish", [])
}

pub fn the_first_goal_precheck_works_before_start_records_its_receipt_test() -> Nil {
  use world <- board.with_world
  let criterion = support.fresh("Ready for the first check")
  let assert #(200, body) = goal.create(world, criterion, [goal.command()])
  let id = board.text(body, ["task", "id"])
  let opened = process.new_subject()
  let accept = world.context.accept_with_choice
  let claim_before_receipt = fn(session, key, text, sandbox, choice) {
    let assert Ok(receipt) = accept(session, key, text, sandbox, choice)
    // A worker can claim after intake commits the binding but before Start
    // records the cycle's receipt.
    let #(turn, claim) = turns.take(world.context, criterion)
    process.send(opened, #(turn, claim, precheck(world, turn)))
    Ok(receipt)
  }
  let racing =
    board.World(
      ..world,
      context: Context(
        ..world.context,
        accept_with_choice: claim_before_receipt,
      ),
    )
  let assert #(200, _) = board.act(racing, id, "start", board.at(0))
  let assert Ok(#(turn, claim, availability)) = process.receive(opened, 0)
  assert availability == #(200, "{\"blocked\":false}")
  assert_checked_claim(claim, has_block_tool: True)
  goal.finish(world, turn, "Done", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "review"
}

fn assert_checked_claim(
  claim: String,
  has_block_tool has_block_tool: Bool,
) -> Nil {
  assert board.text(claim, ["check", "command"]) == "make test"
  assert json.parse(claim, decode.at(["check", "precheck"], decode.bool))
    == Ok(True)
  let assert Ok(tools) =
    json.parse(claim, decode.at(["tools"], decode.list(decode.string)))
  assert list.contains(tools, "card_blocked") == has_block_tool
}

fn precheck(world: board.World, turn: Turn) -> #(Int, String) {
  support.call(world.context, turn, turn.token, "pre-check", "pre-check", [])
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
