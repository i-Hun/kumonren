//// An executor's conversation outlives its first card revision. A member
//// controls the card; only the lead can resume the stopped executor.

import delegation
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/card_runtime_test
import hub/context.{Context}
import hub/delegation_support as split
import hub/question_support
import hub/send_support
import hub/steering_postgres_test as inbox
import hub/support.{type Turn}
import hub/team_board_support.{type World, World} as board
import sessions
import task_comments

fn started(world: World) -> #(Turn, String, String) {
  let lead = split.lead(world).turn
  let title = support.fresh("Card")
  let arguments =
    split.arguments([split.part(title, "")], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let receipt =
    split.call(world.context, lead, arguments) |> send_support.content
  let task = delegation.task_id(lead.id, "split", 0)
  assert string.contains(receipt, task)
  #(lead, task, title)
}

pub fn resume(world: World, lead: Turn, task: String, previous: String) -> Nil {
  let args =
    json.object([
      #("handle", json.string(task)),
      #("attempt", json.string(previous)),
      #("action", json.string("resume")),
      #("text", json.string("Finish the work")),
    ])
    |> json.to_string
  let assert #(200, _) =
    support.call(world.context, lead, lead.token, "send", "send", [
      #("call_id", json.string(previous)),
      #("tool", json.string("control_executor")),
      #("arguments", json.string(args)),
    ])
  Nil
}

pub fn a_resumed_executor_uses_its_new_card_model_without_repricing_history_test() -> Nil {
  use world <- split.with_board
  let sends = process.new_subject()
  let primary = support.provider(sends, support.model, fn() { Nil })
  let local = support.provider(sends, "local", fn() { Nil })
  let world = card_runtime_test.both(world, primary, local)
  // Room for a local request plus the answer at the lead's price, not
  // for an answer priced at the more expensive executor's rate.
  let context =
    Context(..world.context, turn_request_limit: 3, turn_limit_micro: 30_000)
  let world = World(..world, context:)
  let ask = fn(turn: Turn, model, key) {
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body(model),
    )
  }
  let #(lead, task, title) = started(world)
  let #(first, claim) = split.take(context, title)
  assert support.text_of(claim, "model") == support.model
  let assert #(200, _) = ask(first, support.model, "model-1")
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  let assert Ok(_) = sessions.confirm_stop(world.context.turns, first.id, 1)
  assert board.status(world, task) == "ready"
  let path = board.board_path(world.team) <> "/" <> task <> "/model"
  let assert #(200, _) =
    board.post(world, path, "choose", [
      #("model", json.string("local")),
      ..board.at(1)
    ])
  resume(world, lead, task, first.id)
  let #(next, claim) = split.take(world.context, title)
  assert next.id != first.id
  assert support.text_of(claim, "model") == "local"
  let tight = Context(..context, turn_limit_micro: 15_000)
  assert support.call(
      tight,
      next,
      next.token,
      "model-calls",
      "tight",
      support.model_body("local"),
    )
    == #(409, "{\"error\":\"turn_limit_reached\"}")
  let assert #(200, _) = ask(next, "local", "model-1")
  // The new route allows eight requests, but the lead has only one left.
  assert ask(next, "local", "model-2")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  let assert #(200, _) = ask(lead, support.model, "model-1")
  assert support.count(sends) == 3
  let entry = {
    use name <- decode.field("model", decode.string)
    use cost <- decode.field("cost_micro", decode.optional(decode.int))
    decode.success(#(name, cost))
  }
  let rows = decode.at(["attempts"], decode.list(entry))
  assert json.parse(board.read(world, task), rows)
    == Ok([#(support.model, option.None), #("local", option.None)])
}

pub fn two_continuations_keep_prior_progress_and_do_not_repeat_turns_test() -> Nil {
  use world <- split.with_board
  let #(lead, task, title) = started(world)
  let context = world.context
  let #(first, _) = split.take(context, title)
  let record = fn(turn, text) {
    let assert #(200, _) =
      inbox.record(context, turn, "work", [
        json.object([
          #("kind", json.string("user")),
          #("text", json.string("task")),
        ]),
        json.object([
          #("kind", json.string("assistant")),
          #("text", json.string(text)),
          #("reasoning", json.string("")),
          #("tool_calls", json.preprocessed_array([])),
        ]),
      ])
    Nil
  }
  let assert Ok(Some(session)) =
    delegation.executor(world.database, task, lead.id)
  let continue = fn(turn, progress) {
    record(turn, progress)
    assert sessions.stop_turn(context.turns, session, turn.id)
      == Ok(sessions.StopAsked)
    let assert Ok(_) = sessions.confirm_stop(context.turns, turn.id, 1)
    resume(world, lead, task, turn.id)
    split.take(context, title)
  }
  let #(second, _) = continue(first, "Measured width")
  let #(third, claim) = continue(second, "Measured height")
  assert third.id != first.id && third.id != second.id
  assert string.contains(claim, "Measured width")
  assert string.contains(claim, "Measured height")
  split.finish(context, third, "Area")
  assert board.status(world, task) == "done"
}

fn add(world: World, task: String, text: String) -> Nil {
  let assert #(200, _) =
    board.post(
      world,
      board.board_path(world.team) <> "/" <> task <> "/comments",
      support.fresh("note"),
      [
        #("action", json.string("add")),
        #("text", json.string(text)),
      ],
    )
  Nil
}

pub fn only_unread_comments_go_to_the_resumed_turn_and_its_answer_settles_the_card_test() -> Nil {
  use world <- split.with_board
  let #(lead, task, title) = started(world)
  let #(first, _) = split.take(world.context, title)
  let before = board.read(world, task)
  add(world, task, "already read")
  let assert [#(sequence, text)] = inbox.pending(world.context, first)
  let assert #(200, _) =
    inbox.record(world.context, first, "input", [
      inbox.correction(sequence, text),
    ])
  add(world, task, "not yet read")
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  let assert Ok(_) = sessions.confirm_stop(world.context.turns, first.id, 1)
  assert board.status(world, task) == "ready"
  add(world, task, "during stop")
  resume(world, lead, task, first.id)
  let after = board.read(world, task)
  assert board.text(after, ["run", "conversation"])
    == board.text(before, ["run", "conversation"])
  assert board.text(after, ["task", "status"]) == "running"
  let #(next, _) = split.take(world.context, "Finish the work")
  assert board.text(after, ["run", "turn_id"]) == next.id
  add(world, task, "during resume")
  let pending = inbox.pending(world.context, next)
  assert list.map(pending, fn(message) { board.text(message.1, ["text"]) })
    == ["not yet read", "during stop", "during resume"]
  let events =
    list.map(pending, fn(message) { inbox.correction(message.0, message.1) })
  let assert #(200, _) = inbox.record(world.context, next, "input", events)
  split.finish(world.context, next, "Resumed result")
  assert board.status(world, task) == "done"
  let assert Ok(posts) =
    task_comments.list(world.database, "team/" <> world.team, task)
  let assert [reply] = list.filter(posts, fn(post) { post.kind == "agent" })
  assert reply.turn_id == Some(next.id) && reply.text == "Resumed result"
}

pub fn an_old_release_is_harmless_but_cancel_stops_the_resumed_turn_test() -> Nil {
  use world <- split.with_board
  let #(lead, task, _) = started(world)
  let first = board.text(board.read(world, task), ["run", "turn_id"])
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  resume(world, lead, task, first)
  let shown = board.read(world, task)
  let next = board.text(shown, ["run", "turn_id"])
  assert next != first
  let assert #(200, _) = board.act(world, task, "release", board.at(1))
  assert sessions.read_turn(world.database, next) == Ok(sessions.Running)
  let #(turn, _) = split.take(world.context, "Finish the work")
  question_support.waits(world.context, turn, question_support.arguments)
  let paused = board.read(world, task)
  assert board.text(paused, ["run", "state"]) == "waiting"
  assert board.text(paused, ["task", "asks"]) == "question"
  let assert #(200, _) = board.act(world, task, "cancel", [])
  assert sessions.read_turn(world.database, next) == Ok(sessions.Stopped)
  assert board.status(world, task) == "cancelled"
}
