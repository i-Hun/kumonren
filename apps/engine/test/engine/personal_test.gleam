//// A turn of the personal agent against a scripted hub and a sandbox in
//// memory. What a stop does is in `personal_stop_test`.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox.{Hang, Now, printed}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script.{
  asks, bash, claimed, hub, received, renewed, run, says, says_half,
}
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

fn always_renewed() -> fake_hub.Reply {
  renewed
}

/// The names of the tools in a model request.
fn tools(call: Call) -> List(String) {
  let assert Ok(input) =
    json.parse(call.body, decode.at(["input"], decode.string))
  let name = decode.at(["function", "name"], decode.string)
  let assert Ok(names) =
    json.parse(input, decode.at(["tools"], decode.list(name)))
  names
}

pub fn the_agent_works_with_a_file_and_answers_test() {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let finished = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(command) {
      case string.contains(command, "printf %s") {
        True -> printed("")
        False -> printed("proof\n")
      }
    })
  let send =
    hub(
      seen,
      model: fn(call) {
        process.send(requests, call)
        case call.key {
          "model-1" -> asks("write", [#("path", "a"), #("content", "proof")])
          "model-2" -> asks("read", [#("path", "a")])
          _ -> says("It is \"proof\".")
        }
      },
      renew: always_renewed,
    )
  let send = fn(call: Call) {
    case call.key {
      "finish" -> process.send(finished, call.body)
      _ -> Nil
    }
    send(call)
  }
  assert run(send, fake.launcher) == turn.Answered

  // The journal knows of every call before its command.
  let assert [
    "model-1",
    "started",
    write,
    "model-2",
    "started",
    read,
    "model-3",
    "finish",
  ] = received(seen)
  assert string.contains(write, "printf %s") && string.contains(write, "proof")
  assert string.contains(read, "tail -n")

  let assert [first, _, last] = received(requests)
  assert string.contains(first.body, "Prove it")
  assert string.contains(last.body, "1|proof")
  assert tools(first)
    == [
      "read", "search", "write", "edit", "bash", "list_results", "read_result",
      "edit_result",
    ]
  let assert [body] = received(finished)
  assert json.parse(body, decode.at(["answer"], decode.string))
    == Ok("{\"text\":\"It is \\\"proof\\\".\"}")
  assert json.parse(body, decode.at(["private_draft"], decode.string)) == Ok("")
}

pub fn an_answer_without_text_fails_the_turn_test() {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) { Hang })
  let send = hub(seen, model: fn(_) { says(" \n") }, renew: always_renewed)
  assert run(send, fake.launcher) == turn.Failed("empty_answer")
  // Without a command nobody starts the sandbox.
  assert received(seen) == ["model-1", "fail"]
}

pub fn replies_cut_by_the_output_limit_fail_the_turn_test() {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) { Hang })
  let send =
    hub(seen, model: fn(_) { says_half("half") }, renew: always_renewed)
  assert run(send, fake.launcher) == turn.Failed("output_limit_reached")
  assert received(seen) == ["model-1", "model-2", "model-3", "model-4", "fail"]
}

pub fn two_reports_are_compared_without_a_sandbox_test() {
  let ask = fn(sandbox) {
    let seen = process.new_subject()
    let requests = process.new_subject()
    let connected = process.new_subject()
    let fake =
      fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
    let send =
      hub(
        seen,
        model: fn(call) {
          process.send(requests, call)
          says("no answer")
        },
        renew: always_renewed,
      )
    let end =
      turn.run_with(
        send,
        fn(_) {
          process.send(connected, Nil)
          fake.launcher
        },
        hub_client.Turn(..claimed, reports: ["a", "b"], sandbox:),
        model_pause_ms: 0,
        stop_limit_ms: 0,
        finish_batches: False,
        draining: fn() { False },
      )
    assert received(connected) == []
    assert received(seen) == ["model-1", "fail"]
    let assert [request] = received(requests)
    #(end, request)
  }
  let #(end, request) = ask(claimed.sandbox)
  assert end == turn.Failed("reports_not_read")
  assert tools(request)
    == ["atlas.read", "list_results", "read_result", "edit_result"]
  assert #(end, request) == ask(None)
}

pub fn without_reports_and_a_sandbox_nothing_is_asked_test() {
  let seen = process.new_subject()
  let send = hub(seen, model: fn(_) { says("text") }, renew: always_renewed)
  assert fake_hub.run(send, hub_client.Turn(..claimed, sandbox: None))
    == turn.Failed("no_reports")
  assert received(seen) == ["fail"]
}

/// The model may write any name: the requests go where the hub said.
pub fn the_model_cannot_name_another_sandbox_test() {
  let seen = process.new_subject()
  let calls = process.new_subject()
  // The first command finds the sandbox stopped.
  let number = fake_hub.counter()
  let over_http = fn(call: launcher.Call) {
    process.send(calls, #(call.url, call.key))
    case call.method, number() {
      launcher.Put, _ -> Ok(#(204, ""))
      _, 1 -> Ok(#(409, "{\"error\":\"not_running\"}"))
      _, _ ->
        Ok(#(
          200,
          "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"\"}",
        ))
    }
  }
  let send =
    hub(
      seen,
      model: fn(call) {
        let names = [
          #("name", "other"),
          #("sandbox", "other"),
          #("url", "http://other"),
        ]
        case call.key {
          "model-1" -> asks("bash", [#("command", "ls"), ..names])
          "model-2" -> asks("read", [#("path", "../other/a"), ..names])
          _ -> says("text")
        }
      },
      renew: always_renewed,
    )
  let end =
    turn.run_with(
      send,
      launcher.over(over_http, _),
      claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      finish_batches: False,
      draining: fn() { False },
    )
  assert end == turn.Answered
  let sandbox = "http://launcher/v1/sandboxes/local"
  assert received(calls)
    == [
      #(sandbox <> "/commands", "key"),
      #(sandbox, "key"),
      #(sandbox <> "/commands", "key"),
      #(sandbox <> "/commands", "key"),
    ]
}

pub fn a_stopped_sandbox_starts_for_the_first_command_test() {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) {
      printed("a\n")
    })
  let send = hub(seen, model: once("ls", _), renew: always_renewed)
  assert run(send, fake.launcher) == turn.Answered
  assert received(seen)
    == [
      "model-1", "started", "not running: ls", "start", "ls", "model-2",
      "finish",
    ]
}

/// Runs one command and then answers.
fn once(command: String, call: Call) -> fake_hub.Reply {
  case call.key {
    "model-1" -> bash(command)
    _ -> says("text")
  }
}

pub fn a_sandbox_that_does_not_run_is_started_once_test() {
  use #(start, tried) <- list.each([
    #(Ok(Nil), ["ls", "start", "ls"]),
    #(Error(Nil), ["ls", "start"]),
  ])
  let seen = process.new_subject()
  let requests = process.new_subject()
  let launcher =
    launcher.Launcher(
      start: fn() {
        process.send(seen, "start")
        start
      },
      run: fn(command, _) {
        process.send(seen, command)
        Error(agent_loop.sandbox_not_running())
      },
      stop: fn() { Ok(Nil) },
      state: fn() { Ok(launcher.Stopped) },
    )
  let send =
    hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("ls", call)
      },
      renew: always_renewed,
    )
  assert run(send, launcher) == turn.Answered
  assert received(seen)
    == list.flatten([["model-1", "started"], tried, ["model-2", "finish"]])
  let assert [_, second] = received(requests)
  assert string.contains(second, "the call did not run")
}

pub fn a_command_with_an_unknown_outcome_is_not_sent_again_test() {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(Error(agent_loop.sandbox_unavailable()))
    })
  let send =
    hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("ls", call)
      },
      renew: always_renewed,
    )
  assert run(send, fake.launcher) == turn.Answered
  assert received(seen) == ["model-1", "started", "ls", "model-2", "finish"]
  let assert [_, second] = received(requests)
  assert string.contains(second, "the call may have run")
}

/// The next engine does not run the command again, though nobody knows whether
/// it has ended.
pub fn an_engine_that_dies_during_a_command_test() {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
  let send =
    hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("work", call)
      },
      renew: always_renewed,
    )
  let killed = process.spawn_unlinked(fn() { run(send, fake.launcher) })
  personal_script.wait_for(fake, 1)
  process.kill(killed)

  assert run(send, fake.launcher) == turn.Answered
  assert received(seen) == ["model-1", "started", "work", "model-2", "finish"]
  let assert [_, second] = received(requests)
  assert string.contains(second, "исход неизвестен")
}
