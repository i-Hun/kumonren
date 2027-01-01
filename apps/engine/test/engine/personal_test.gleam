//// A turn of the personal agent against a scripted hub and a sandbox in
//// memory. What a stop does is in `personal_stop_test`.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox.{Hang, Now}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script
import engine/plugins
import engine/project_context
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

fn always_renewed() -> fake_hub.Reply {
  personal_script.renewed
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

pub fn the_agent_works_with_a_file_and_answers_test() -> Nil {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let finished = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(command) {
      case string.contains(command, "printf %s") {
        True -> fake_sandbox.printed("")
        False -> fake_sandbox.printed("proof\n")
      }
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(requests, call)
        case call.key {
          "model-1" ->
            personal_script.asks("write", [
              #("path", "a"),
              #("content", "proof"),
            ])
          "model-2" -> personal_script.asks("read", [#("path", "a")])
          _ -> personal_script.says("It is \"proof\".")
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
  assert personal_script.run(send, fake.launcher) == turn.Answered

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
  ] = personal_script.received(seen)
  assert string.contains(write, "printf %s") && string.contains(write, "proof")
  assert string.contains(read, "tail -n")

  let assert [first, _, last] = personal_script.received(requests)
  assert string.contains(first.body, "Prove it")
  assert string.contains(last.body, "1|proof")
  assert tools(first)
    == [
      "read", "search", "write", "edit", "bash", "process", "get_file",
      "send_file", "task_checkout", "tasks", "skills", "read_result",
    ]
  let assert [body] = personal_script.received(finished)
  assert json.parse(body, decode.at(["answer"], decode.string))
    == Ok("{\"text\":\"It is \\\"proof\\\".\"}")
  assert json.parse(body, decode.at(["private_draft"], decode.string)) == Ok("")
}

pub fn an_answer_without_text_fails_the_turn_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) { Hang })
  let send =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says(" \n") },
      renew: always_renewed,
    )
  assert personal_script.run(send, fake.launcher) == turn.Failed("empty_answer")
  // Asked again three times. Without a command nobody starts the sandbox.
  assert personal_script.received(seen)
    == ["model-1", "model-2", "model-3", "model-4", "fail"]
}

pub fn replies_cut_by_the_output_limit_fail_the_turn_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) { Hang })
  let send =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says_half("half") },
      renew: always_renewed,
    )
  assert personal_script.run(send, fake.launcher)
    == turn.Failed("output_limit_reached")
  assert personal_script.received(seen)
    == ["model-1", "model-2", "model-3", "model-4", "fail"]
}

pub fn two_reports_are_compared_without_a_sandbox_test() -> Nil {
  let ask = fn(sandbox) {
    let seen = process.new_subject()
    let requests = process.new_subject()
    let connected = process.new_subject()
    let fake =
      fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
    let send =
      personal_script.hub(
        seen,
        model: fn(call) {
          process.send(requests, call)
          personal_script.says("no answer")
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
        hub_client.Turn(
          ..personal_script.claimed,
          reports: ["a", "b"],
          sandbox:,
        ),
        model_pause_ms: 0,
        stop_limit_ms: 0,
        steer_policy: agent_loop.skip_batches,
        draining: fn() { False },
      )
    assert personal_script.received(connected) == []
    assert personal_script.received(seen) == ["model-1", "fail"]
    let assert [request] = personal_script.received(requests)
    #(end, request)
  }
  let #(end, request) = ask(personal_script.claimed.sandbox)
  assert end == turn.Failed("reports_not_read")
  assert tools(request)
    == ["atlas.read", "list_results", "read_result", "edit_result"]
  assert #(end, request) == ask(None)
}

/// The model may write any name: the requests go where the hub said.
pub fn the_model_cannot_name_another_sandbox_test() -> Nil {
  let seen = process.new_subject()
  let calls = process.new_subject()
  // The first command finds the sandbox stopped.
  let number = fake_hub.counter()
  let over_http = fn(call: launcher.Call) {
    process.send(calls, #(call.url, call.key))
    case call.method, number() {
      launcher.Put, _ -> Ok(#(204, ""))
      launcher.Get, 1 | launcher.Post, 1 ->
        Ok(#(409, "{\"error\":\"not_running\"}"))
      launcher.Get, _ | launcher.Post, _ ->
        Ok(#(
          200,
          "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"\"}",
        ))
    }
  }
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        let names = [
          #("name", "other"),
          #("sandbox", "other"),
          #("url", "http://other"),
        ]
        case call.key {
          "model-1" ->
            personal_script.asks("bash", [#("command", "ls"), ..names])
          "model-2" ->
            personal_script.asks("read", [#("path", "../other/a"), ..names])
          _ -> personal_script.says("text")
        }
      },
      renew: always_renewed,
    )
  let end =
    turn.run_with(
      send,
      launcher.over(over_http, _),
      personal_script.claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
  let sandbox = "http://launcher/v1/sandboxes/local"
  assert personal_script.received(calls)
    == [
      // The look for plugins at the start of the turn.
      #(sandbox <> "/commands", "key"),
      #(sandbox, "key"),
      #(sandbox <> "/commands", "key"),
      #(sandbox <> "/commands", "key"),
      #(sandbox <> "/commands", "key"),
      #(sandbox <> "/commands", "key"),
    ]
}

pub fn a_stopped_sandbox_starts_for_the_first_command_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) {
      fake_sandbox.printed("a\n")
    })
  let send =
    personal_script.hub(seen, model: once("ls", _), renew: always_renewed)
  assert personal_script.run(send, fake.launcher) == turn.Answered
  assert personal_script.received(seen)
    == [
      "model-1", "started", "not running: ls", "start", "ls", "model-2",
      "finish",
    ]
}

/// Runs one command and then answers.
fn once(command: String, call: Call) -> fake_hub.Reply {
  case call.key {
    "model-1" -> personal_script.bash(command)
    _ -> personal_script.says("text")
  }
}

pub fn a_sandbox_that_does_not_run_is_started_once_test() -> Nil {
  use #(start, tried) <- list.each([
    #(Ok(Nil), ["ls", "start", "ls"]),
    #(Error(launcher.Refused(503)), ["ls", "start"]),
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
        // The look for project files at the start of the turn is not recorded
        // and starts nothing: this sandbox runs for it. So it does for the
        // checkpoint, which `checkpoint_test` is about.
        case
          command == project_context.guidance_command()
          || command == plugins.load_command()
          || fake_sandbox.is_checkpoint(command)
        {
          True -> {
            let assert fake_sandbox.Now(outcome) = fake_sandbox.printed("")
            outcome
          }
          False -> {
            process.send(seen, fake_sandbox.own_text(command))
            Error(agent_loop.sandbox_not_running)
          }
        }
      },
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      stop: fn() { Ok(Nil) },
      state: fn() { Ok(launcher.Stopped) },
    )
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("ls", call)
      },
      renew: always_renewed,
    )
  assert personal_script.run(send, launcher) == turn.Answered
  assert personal_script.received(seen)
    == list.flatten([["model-1", "started"], tried, ["model-2", "finish"]])
  let assert [_, second] = personal_script.received(requests)
  assert string.contains(second, "the call did not run")
}

pub fn a_command_with_an_unknown_outcome_is_not_sent_again_test() -> Nil {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(Error(agent_loop.sandbox_unavailable))
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("ls", call)
      },
      renew: always_renewed,
    )
  assert personal_script.run(send, fake.launcher) == turn.Answered
  assert personal_script.received(seen)
    == ["model-1", "started", "ls", "model-2", "finish"]
  let assert [_, second] = personal_script.received(requests)
  assert string.contains(second, "the call may have run")
}

/// The first engine dies while the sandbox starts a background process.
pub fn an_engine_restart_does_not_start_a_process_twice_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" ->
            personal_script.asks_with("bash", [
              #("command", json.string("serve")),
              #("background", json.bool(True)),
            ])
          _ -> personal_script.says("text")
        }
      },
      renew: always_renewed,
    )
  let killed =
    process.spawn_unlinked(fn() { personal_script.run(send, fake.launcher) })
  personal_script.wait_for(fake, 1)
  process.kill(killed)

  assert personal_script.run(send, fake.launcher) == turn.Answered
  let starts =
    list.filter(personal_script.received(seen), string.contains(_, "serve"))
  assert list.length(starts) == 1
}

/// The next engine does not run the command again, though nobody knows whether
/// it has ended.
pub fn an_engine_that_dies_during_a_command_test() -> Nil {
  let seen = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        once("work", call)
      },
      renew: always_renewed,
    )
  let killed =
    process.spawn_unlinked(fn() { personal_script.run(send, fake.launcher) })
  personal_script.wait_for(fake, 1)
  process.kill(killed)

  assert personal_script.run(send, fake.launcher) == turn.Answered
  assert personal_script.received(seen)
    == ["model-1", "started", "work", "model-2", "finish"]
  let assert [_, second] = personal_script.received(requests)
  assert string.contains(second, "исход неизвестен")
}
