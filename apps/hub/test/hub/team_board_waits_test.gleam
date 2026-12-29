//// The board shows that the agent of a task waits for its person.

import approvals
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/question_support
import hub/send_support
import hub/support
import hub/team_board_support.{type World} as board
import people

/// Whether the task waits, in the list and in the read of the task alone, and
/// for what.
fn waits(world: World, task: String) -> #(Bool, Bool, Option(String)) {
  let assert #(200, listed) = board.get(world, board.board_path(world.team))
  let entry = {
    use id <- decode.field("id", decode.string)
    use waits <- decode.field("waits_for_person", decode.bool)
    use asks <- decode.field("asks", decode.optional(decode.string))
    decode.success(#(id, #(waits, asks)))
  }
  let assert Ok(tasks) =
    json.parse(listed, decode.at(["tasks"], decode.list(entry)))
  let assert Ok(in_list) = list.key_find(tasks, task)
  let assert Ok(alone) =
    json.parse(
      board.read(world, task),
      decode.at(["task", "waits_for_person"], decode.bool),
    )
  #(in_list.0, alone, in_list.1)
}

fn run(world: World) -> #(String, support.Turn) {
  let title = support.fresh("Waits")
  let task = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  #(task, turn)
}

pub fn a_task_waits_for_an_approval_test() -> Nil {
  use world <- board.with_world
  let #(task, turn) = run(world)
  let other = board.added(world, "Not started", "agent")
  assert waits(world, task) == #(False, False, None)
  let assert Ok(approvals.Waiting(_)) =
    approvals.request(
      approvals.postgres(world.database),
      mode: approvals.AlwaysAsk,
      request_id: support.fresh("card"),
      turn_id: turn.id,
      tool: "bash",
      arguments: "{}",
      approvers: [people.local_user.id],
      ttl_seconds: 600,
    )
  let assert #(200, _) = send_support.wait(world.context, turn)
  assert waits(world, task) == #(True, True, Some("approval"))
  assert waits(world, other) == #(False, False, None)
}

pub fn a_task_waits_for_an_answer_test() -> Nil {
  use world <- board.with_world
  let #(task, turn) = run(world)
  question_support.waits(world.context, turn, question_support.arguments)
  assert waits(world, task) == #(True, True, Some("question"))
}
