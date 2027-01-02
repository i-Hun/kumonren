//// Run the actual engine turn and its sandbox commands on a disposable Git repo.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client
import engine/launcher.{type Launcher, Launcher}
import engine/personal_script
import engine/plugins
import engine/task_checkout_git_test as git
import engine/tools
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

const first = "conversation-a"

fn claim(
  conversation: String,
  question: String,
  command: Option(String),
  home: String,
) -> hub_client.Turn {
  let body =
    json.object([
      #("turn_id", json.string("t1")),
      #("token", json.string("turn-token")),
      #("model", json.string("m")),
      #("model_profile", json.string("guided")),
      #("reports", json.array([], json.string)),
      #("claim_seconds", json.int(3)),
      #("question", json.string(question)),
      #("tools", json.array([], json.string)),
      #("sandbox", case home {
        "" -> json.null()
        _ ->
          json.object([
            #("url", json.string("http://launcher")),
            #("name", json.string("local")),
            #("key", json.string("key")),
            #("home", json.string(home)),
          ])
      }),
      #(
        "worktree",
        json.object([
          #(
            "conversation",
            json.string(string.lowercase(tools.sha256(conversation))),
          ),
          #("command", json.nullable(command, json.string)),
        ]),
      ),
    ])
  let assert hub_client.Claimed(claimed) =
    hub_client.claim(
      fn(_) { Ok(#(200, json.to_string(body))) },
      "token",
      "claim",
      False,
    )
  claimed
}

pub fn local(dir: String) -> Launcher {
  Launcher(
    start: fn() { panic as "already running" },
    stop: fn() { Ok(Nil) },
    state: fn() { Ok(launcher.Running) },
    keyed: fn(_, _, _) { panic as "unexpected keyed command" },
    resume_keyed: fn(_) { panic as "unexpected keyed resume" },
    run: fn(command, _) {
      let #(code, text) = case
        fake_sandbox.is_checkpoint(command) || command == plugins.load_command()
      {
        True -> #(0, "")
        False ->
          case git.shell(dir, "bash -c \"$1\"", [command]) {
            Ok(text) -> #(0, text)
            Error(problem) -> problem
          }
      }
      Ok(agent_loop.sandbox_output(
        text:,
        exit_code: code,
        ending: agent_loop.exited,
        extent: agent_loop.whole,
      ))
    },
  )
}

fn run(
  launcher: Launcher,
  claimed: hub_client.Turn,
  model: fn(hub_client.Call) -> fake_hub.Reply,
) -> List(hub_client.Call) {
  let hub =
    fake_hub.start(fn(action, call) {
      case action {
        "model-calls" -> model(call)
        "renew" -> personal_script.renewed
        "finish" -> Ok(#(200, "{}"))
        _ -> panic as "unexpected hub action"
      }
    })
  let end = personal_script.run_turn(hub.send, launcher, claimed)
  let calls = hub.calls()
  process.kill(hub.pid)
  assert end == turn.Answered
  calls
}

pub fn switch(launcher: Launcher, command: String, home: String) -> String {
  let calls =
    run(launcher, claim(first, command, Some(command), home), fn(_) {
      personal_script.says("the model must not answer a switch")
    })
  assert !list.any(calls, fn(call) { fake_hub.action(call) == "model-calls" })
  let assert [finish] = list.filter(calls, fn(call) { call.key == "finish" })
  finish.body
}

fn ask(
  number: Int,
  name: String,
  fields: List(#(String, String)),
) -> fake_hub.Reply {
  let arguments =
    json.object(
      list.map(fields, fn(field) { #(field.0, json.string(field.1)) }),
    )
  let output =
    json.object([
      #("content", json.string("")),
      #("cut", json.bool(False)),
      #(
        "tool_calls",
        json.array([number], fn(number) {
          json.object([
            #("id", json.string("call-" <> int.to_string(number))),
            #("name", json.string(name)),
            #("arguments", json.string(json.to_string(arguments))),
          ])
        }),
      ),
    ])
  Ok(#(
    200,
    json.to_string(
      json.object([#("output", json.string(json.to_string(output)))]),
    ),
  ))
}

pub fn explicit_switch_routes_shell_and_file_tools_without_changing_project_test() -> Nil {
  use dir, base <- git.fixture
  let assert Ok(_) =
    git.shell(
      dir,
      "printf staged > project/same; git -C project add same; printf dirty > project/same
printf untouched > project/untracked; printf sandbox-home > location
printf '%s\\n' \"$(git -C project rev-parse HEAD)\" \"$(git -C project symbolic-ref HEAD)\" > original-head
cp project/.git/index original-index",
      [],
    )
  let launcher = local(dir)
  let select = "/worktree " <> base
  let first_answer = switch(launcher, select, "kept")
  assert string.contains(first_answer, base)
  let calls =
    run(launcher, claim(first, "See @file:same", None, "kept"), fn(call) {
      case call.key {
        "model-1" ->
          ask(1, "bash", [
            #(
              "command",
              "printf shell-created > from-shell; printf 'checkout-guide' > AGENTS.md",
            ),
          ])
        "model-2" -> ask(2, "read", [#("path", "from-shell")])
        "model-3" ->
          ask(3, "write", [
            #("path", "from-files"),
            #("content", "file-created"),
          ])
        "model-4" ->
          ask(4, "edit", [
            #("path", "from-files"),
            #("old_text", "file-created"),
            #("new_text", "file-edited"),
          ])
        "model-5" ->
          ask(5, "search", [
            #("pattern", "file-edited"),
            #("path", "from-files"),
          ])
        "model-6" ->
          ask(6, "bash", [#("command", "cat from-files; git rev-parse HEAD")])
        _ -> personal_script.says("Done")
      }
    })
  let history =
    string.join(
      list.filter_map(calls, fn(call) {
        case fake_hub.action(call) {
          "events" -> Ok(call.body)
          _ -> Error(Nil)
        }
      }),
      "\n",
    )
  assert string.contains(history, "@file:same\\noriginal")
  assert string.contains(history, "1|shell-created")
  assert string.contains(history, "from-files:1:file-edited")
  assert string.contains(history, "file-edited" <> base)

  assert switch(launcher, select, "kept") == first_answer
  assert string.contains(
    switch(launcher, "/worktree " <> string.repeat("0", 40), "kept"),
    "commit",
  )
  check_file(launcher, first, "kept", "from-files", "file-edited")
  check_file(launcher, "conversation-b", "kept", "location", "sandbox-home")
  assert string.contains(switch(launcher, select, "main_busy"), "unavailable")
  check_file(launcher, first, "main_busy", "location", "sandbox-home")
  let _ = switch(launcher, "/worktree off", "kept")
  check_file(launcher, first, "kept", "location", "sandbox-home")
  assert switch(launcher, select, "kept") == first_answer
  check_file(launcher, first, "kept", "from-files", "file-edited")
  check_file(launcher, first, "kept", "AGENTS.md", "checkout-guide")
  let assert Ok(_) =
    git.shell(
      dir,
      "[[ ! -e from-shell && ! -e from-files && ! -e AGENTS.md ]]
[[ $(cat project/same) == dirty && $(cat project/untracked) == untouched ]]
[[ $(git -C project show :same) == staged ]]
cmp project/.git/index original-index
printf '%s\\n' \"$(git -C project rev-parse HEAD)\" \"$(git -C project symbolic-ref HEAD)\" | cmp - original-head",
      [],
    )
  Nil
}

pub fn malformed_or_unattested_requests_and_missing_sandboxes_do_not_switch_test() -> Nil {
  use dir, base <- git.fixture
  let launcher = local(dir)
  let select = "/worktree " <> base
  for_invalid(launcher, [
    "/worktree",
    select <> " ",
    "/worktree " <> string.uppercase(base),
    "/worktree off\n",
    "/worktree ../project",
  ])
  let absent = Launcher(..launcher, state: fn() { Ok(launcher.Absent) })
  assert string.contains(switch(absent, select, "kept"), "unavailable")
  assert string.contains(switch(launcher, select, ""), "unavailable")
  let calls =
    run(launcher, claim(first, select, None, "kept"), fn(_) {
      personal_script.says("Ordinary chat")
    })
  assert list.any(calls, fn(call) { fake_hub.action(call) == "model-calls" })
  let assert Ok(_) = git.shell(dir, "test ! -e .kumonren/worktrees", [])
  Nil
}

fn for_invalid(launcher: Launcher, requests: List(String)) -> Nil {
  use command <- list.each(requests)
  assert string.contains(switch(launcher, command, "kept"), "40-digit")
}

pub fn a_replacement_claim_finishes_the_journaled_result_without_reswitching_test() -> Nil {
  use dir, base <- git.fixture
  let launcher = local(dir)
  let select = "/worktree " <> base
  let claimed = claim(first, select, Some(select), "kept")
  let hub =
    fake_hub.start(fn(action, _) {
      case action {
        "renew" -> personal_script.renewed
        "finish" -> Ok(#(200, "{}"))
        _ -> panic as "unexpected request"
      }
    })
  let first_finish = process.new_subject()
  let lost = fn(call: hub_client.Call) {
    case call.key {
      "finish" -> {
        process.send(first_finish, call.body)
        Ok(#(409, "{\"error\":\"claim_lost\"}"))
      }
      _ -> hub.send(call)
    }
  }
  assert personal_script.run_turn(lost, launcher, claimed) == turn.ClaimLost
  let assert Ok(answer) = process.receive(first_finish, 1000)
  let no_shell =
    Launcher(..launcher, run: fn(_, _) { panic as "already switched" })
  let retry = hub_client.Turn(..claimed, token: "replacement")
  assert personal_script.run_turn(hub.send, no_shell, retry) == turn.Answered
  let assert [finish] =
    list.filter(hub.calls(), fn(call) { call.key == "finish" })
  assert finish.body == answer
  let assert [opening] =
    list.filter(hub.calls(), fn(call) { fake_hub.action(call) == "events" })
  assert opening.key == "journal-0"
  assert string.contains(opening.body, "\"kind\":\"opening\"")
  assert string.contains(opening.body, "\"worktree\":true")
  process.kill(hub.pid)
}

pub fn a_replacement_answers_pending_steering_with_selected_project_context_test() -> Nil {
  use dir, base <- git.fixture
  let launcher = local(dir)
  let assert Ok(_) =
    git.shell(
      dir,
      "printf 'Selected project guidance\\n' > project/AGENTS.md; git -C project add AGENTS.md; git -C project commit -qm guidance",
      [],
    )
  let assert Ok(commit) = git.shell(dir, "git -C project rev-parse HEAD", [])
  let select = "/worktree " <> string.trim(commit)
  let claimed = claim(first, select, Some(select), "kept")
  let finishes = fake_hub.counter()
  let pulls = fake_hub.counter()
  let hub =
    fake_hub.start(fn(action, call) {
      case action {
        "renew" -> personal_script.renewed
        "finish" ->
          case finishes() {
            1 -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
            2 -> Ok(#(409, "{\"error\":\"steering_pending\"}"))
            _ -> Ok(#(200, "{}"))
          }
        "model-calls" ->
          case call.key {
            "model-2" -> ask(1, "read", [#("path", "AGENTS.md")])
            _ -> personal_script.says("Follow-up answered")
          }
        _ -> panic as "unexpected request"
      }
    })
  assert personal_script.run_turn(hub.send, launcher, claimed) == turn.ClaimLost
  let assert Ok(_) =
    git.shell(dir, "git -C project reset --hard \"$1\" >/dev/null", [base])
  let send = fn(call) {
    case fake_hub.action(call) {
      "steering" ->
        case pulls() {
          1 ->
            Ok(#(
              200,
              "{\"messages\":[{\"sequence\":1,\"text\":\"Read the project guidance\"}]}",
            ))
          _ -> Ok(#(200, "{\"messages\":[]}"))
        }
      _ -> hub.send(call)
    }
  }
  let retry = hub_client.Turn(..claimed, token: "replacement")
  assert personal_script.run_turn(send, launcher, retry) == turn.Answered
  let calls = hub.calls()
  process.kill(hub.pid)
  let assert [request, _] =
    list.filter(calls, fn(call) { fake_hub.action(call) == "model-calls" })
  let assert Ok(input) =
    json.parse(request.body, decode.at(["input"], decode.string))
  assert string.contains(input, "Selected project guidance")
  assert string.contains(input, "Read the project guidance")
  assert string.contains(
    input,
    "starts in this conversation's selected checkout",
  )
  assert string.contains(input, "\"name\":\"read\"")
  assert list.any(calls, fn(call) {
    fake_hub.action(call) == "events"
    && string.contains(call.body, "\"kind\":\"tool_result\"")
    && string.contains(call.body, "Selected project guidance")
  })
}

pub fn check_file(
  launcher: Launcher,
  conversation: String,
  home: String,
  file: String,
  expected: String,
) -> Nil {
  let calls =
    run(launcher, claim(conversation, "Check the file", None, home), fn(call) {
      case call.key {
        "model-1" -> ask(1, "read", [#("path", file)])
        _ -> personal_script.says("Done")
      }
    })
  assert list.any(calls, fn(call) {
    fake_hub.action(call) == "events" && string.contains(call.body, expected)
  })
}
