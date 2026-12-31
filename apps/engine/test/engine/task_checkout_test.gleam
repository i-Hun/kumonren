import agent_loop
import engine/commands
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal
import engine/personal_script
import engine/tools
import engine/turn
import engine/worktree_scope
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

const base = "0123456789abcdef0123456789abcdef01234567"

const board = "{\"task\":{\"id\":\"a\",\"status\":\"running\",\"model\":\"m\"}}"

pub fn a_checkout_is_authorized_before_the_command_and_guides_edits_test() -> Nil {
  let seen = process.new_subject()
  let answers = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let hub =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" ->
            personal_script.asks("task_checkout", [
              #("task", "a"),
              #("commit", base),
            ])
          _ -> {
            process.send(answers, call)
            personal_script.says("done")
          }
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "tasks" -> {
        process.send(seen, call.token <> call.path <> call.body)
        Ok(#(200, board))
      }
      _ -> hub(call)
    }
  }
  assert personal_script.run(send, fake.launcher) == turn.Answered
  let assert [second] = personal_script.received(answers)
  let assert Ok(input) =
    json.parse(second.body, decode.at(["input"], decode.string))
  let content = decode.at(["content"], decode.string)
  let assert Ok(messages) =
    json.parse(input, decode.at(["messages"], decode.list(content)))
  let assert Ok(reply) = list.last(messages)
  assert string.contains(
    reply,
    "cd .kumonren/tasks/" <> tools.digest("a") <> "/work",
  )
    as reply
  assert string.contains(reply, base)
  let assert ["model-1", "started", request, _, "model-2", "finish"] =
    personal_script.received(seen)
  assert request
    == "turn-token/internal/v1/turns/t1/tasks{\"action\":\"checkout\",\"task\":\"a\"}"
}

fn checkout(task: String, commit: String) -> agent_loop.ToolCall {
  agent_loop.tool_call(
    "call",
    "task_checkout",
    json.object([#("task", json.string(task)), #("commit", json.string(commit))])
      |> json.to_string,
  )
}

pub fn only_a_running_task_on_the_turn_board_can_reach_the_sandbox_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let door = commands.start(open: 0)
  let claimed = personal_script.claimed
  let assert Some(disk) = claimed.sandbox
  let written =
    hub_client.WrittenAgent(
      "agent",
      "",
      hub_client.NamesNoSkills,
      shared: False,
    )
  let listed = Ok(#(200, board))
  let refused = fn(turn, answer, call) {
    let agent =
      personal.assignment(
        fn(_) { answer },
        turn,
        fake.launcher,
        door,
        worktree_scope.Home,
      )
    assert agent_loop.report_outcome(agent.execute(call)) == "errored"
  }
  let valid = checkout("a", base)
  list.each(
    [
      hub_client.Turn(..claimed, sandbox: None),
      hub_client.Turn(
        ..claimed,
        sandbox: Some(hub_client.Sandbox(..disk, home: hub_client.OneTurn)),
      ),
      hub_client.Turn(
        ..claimed,
        sandbox: Some(hub_client.Sandbox(..disk, home: hub_client.MainBusy)),
      ),
      hub_client.Turn(..claimed, agent: Some(written)),
    ],
    fn(turn) { refused(turn, listed, valid) },
  )
  refused(claimed, Ok(#(403, "{\"error\":\"tool_denied\"}")), valid)
  refused(claimed, Ok(#(200, "{\"task\":{\"id\":\"a\"}}")), valid)
  refused(claimed, listed, checkout("foreign", base))
  refused(
    claimed,
    Ok(#(200, "{\"task\":{\"id\":\"b\",\"status\":\"done\",\"model\":\"m\"}}")),
    checkout("b", base),
  )
  refused(
    claimed,
    Ok(#(
      200,
      "{\"task\":{\"id\":\"c\",\"status\":\"running\",\"model\":\"other\"}}",
    )),
    checkout("c", base),
  )
  refused(
    claimed,
    Ok(#(200, "{\"task\":{\"id\":\"d\",\"status\":\"running\",\"model\":null}}")),
    checkout("d", base),
  )
  list.each(
    [
      "",
      "HEAD",
      "0123456",
      base <> "a",
      string.uppercase(base),
      string.drop_end(base, 1) <> ";",
    ],
    fn(commit) { refused(claimed, listed, checkout("a", commit)) },
  )
  refused(
    claimed,
    listed,
    agent_loop.tool_call("call", "task_checkout", "{\"task\":\"a\"}"),
  )
  assert commands.close(door) == 0
  refused(claimed, listed, valid)
  assert personal_script.received(seen) == []
  commands.end(door)
}

pub fn lost_checkout_reply_stays_open_across_restart_until_stop_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.Now(Error(agent_loop.sandbox_unavailable))
    })
  let hub =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" ->
            personal_script.asks("task_checkout", [
              #("task", "a"),
              #("commit", base),
            ])
          _ -> personal_script.for_a_minute()
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "tasks" -> Ok(#(200, board))
      _ -> hub(call)
    }
  }
  let first =
    process.spawn_unlinked(fn() { personal_script.run(send, fake.launcher) })
  let assert Ok("model-1") = process.receive(seen, 5000)
  let assert Ok("started") = process.receive(seen, 5000)
  let assert Ok(_) = process.receive(seen, 5000)
  let assert Ok("model-2") = process.receive(seen, 5000)
  process.kill(first)
  let stopping = fn(call: Call) {
    case call.key {
      "renew" -> personal_script.turn_stopped
      _ -> send(call)
    }
  }
  assert personal_script.run(stopping, fake.launcher) == turn.Stopped
  assert list.contains(personal_script.received(seen), "stop")
}
