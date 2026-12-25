//// The `tasks` tool of the personal agent: what it sends to the hub, what the
//// model reads and how a turn goes on from the board after a restart.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call}
import engine/launcher
import engine/model_profile.{Free, Guided}
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string

const listed =
  "{\"tasks\":[{\"id\":\"task-a\",\"title\":\"Send the letter\",\"body\":\"To all\",\"status\":\"running\",\"parts\":[]},{\"id\":\"task-b\",\"title\":\"Report\",\"status\":\"done\",\"parts\":[\"task-c\",\"task-d\"]}]}"

const done =
  "{\"task\":{\"id\":\"task-a\",\"title\":\"Send the letter\",\"body\":\"To all\",\"status\":\"done\",\"parts\":[]}}"

/// Answers the board requests and keeps them.
fn with_board(
  send: hub_client.Send,
  requests: process.Subject(Call),
  answer: fn(Call) -> fake_hub.Reply,
) -> hub_client.Send {
  fn(call: Call) {
    case fake_hub.action(call) {
      "tasks" -> {
        process.send(requests, call)
        answer(call)
      }
      _ -> send(call)
    }
  }
}

/// The content of the last message of a model request.
fn last_message(call: Call) -> String {
  let assert Ok(input) =
    json.parse(call.body, decode.at(["input"], decode.string))
  let content = decode.at(["content"], decode.string)
  let assert Ok(messages) =
    json.parse(input, decode.at(["messages"], decode.list(content)))
  let assert Ok(last) = list.last(messages)
  last
}

/// The model asks once and then answers. Gives the board requests and what
/// the model read.
fn ask(
  profile: model_profile.ModelProfile,
  arguments: List(#(String, String)),
  answer: fake_hub.Reply,
) -> #(List(Call), List(Call)) {
  let seen = process.new_subject()
  let models = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(models, call)
        case call.key {
          "model-1" -> personal_script.asks("tasks", arguments)
          _ -> personal_script.says("text")
        }
      },
      renew: fn() { personal_script.renewed },
    )
    |> with_board(requests, fn(_) { answer })
  let end =
    turn.run_with(
      send,
      fn(_) { fake.launcher },
      hub_client.Turn(..personal_script.claimed, profile:),
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
  #(personal_script.received(requests), personal_script.received(models))
}

pub fn both_profiles_offer_the_board_and_send_a_call_with_one_key_test() -> Nil {
  use profile <- list.each([Free, Guided])
  let arguments = [#("action", "list")]
  let answer = Ok(#(200, listed))
  let #(requests, models) = ask(profile, arguments, answer)
  let assert [request] = requests
  assert request.path == "/internal/v1/turns/t1/tasks"
  assert request.body == "{\"action\":\"list\"}"
  assert string.starts_with(request.key, "task-")
  assert string.length(request.key) == 37
  let #(again, _) = ask(profile, arguments, answer)
  let assert [repeated] = again
  assert repeated.key == request.key

  let assert [first, second] = models
  assert string.contains(first.body, "\\\"name\\\":\\\"tasks\\\"")
  assert last_message(second)
    == "task-a [running] Send the letter\n  To all\ntask-b [done] Report (parts: task-c, task-d)"
}

pub fn every_field_of_a_call_reaches_the_hub_test() -> Nil {
  let arguments = [
    #("action", "add"),
    #("task", "task-a"),
    #("title", "Part"),
    #("body", "Text"),
    #("part_of", "task-b"),
  ]
  let #(requests, models) = ask(Guided, arguments, Ok(#(200, done)))
  let assert [request] = requests
  assert request.body
    == "{\"action\":\"add\",\"task\":\"task-a\",\"title\":\"Part\",\"body\":\"Text\",\"part_of\":\"task-b\"}"
  let assert [_, second] = models
  assert last_message(second) == "task-a [done] Send the letter\n  To all"
}

pub fn an_empty_board_and_a_refusal_are_read_by_the_model_test() -> Nil {
  let arguments = [#("action", "list")]
  let #(_, models) = ask(Free, arguments, Ok(#(200, "{\"tasks\":[]}")))
  let assert [_, second] = models
  assert last_message(second) == "the board has no tasks"

  let refusal = Ok(#(409, "{\"error\":\"unfinished_parts\"}"))
  let #(_, models) = ask(Free, arguments, refusal)
  let assert [_, second] = models
  assert string.contains(last_message(second), "unfinished_parts")
}

/// A task left running is continued without another start.
pub fn a_refused_start_of_a_running_task_says_how_to_go_on_test() -> Nil {
  let arguments = [#("action", "start"), #("task", "task-a")]
  let refusal = Ok(#(409, "{\"error\":\"already_running\"}"))
  let #(_, models) = ask(Free, arguments, refusal)
  let assert [first, second] = models
  assert string.contains(
    first.body,
    "A running task is continued without start",
  )
  assert string.contains(last_message(second), "already_running")
  assert string.contains(last_message(second), "Do not start it again")
}

/// The engine dies after a command with an effect outside and after its task
/// was done. The next engine reads that and does not run the command again.
pub fn a_restarted_turn_continues_from_the_board_test() -> Nil {
  let seen = process.new_subject()
  let models = process.new_subject()
  let requests = process.new_subject()
  let waiting = process.new_subject()
  let number = fake_hub.counter()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("sent")
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> personal_script.bash("send-letter")
          "model-2" ->
            personal_script.asks("tasks", [
              #("action", "done"),
              #("task", "task-a"),
            ])
          "model-3" ->
            case number() {
              1 -> {
                process.send(waiting, Nil)
                personal_script.for_a_minute()
              }
              _ -> {
                process.send(models, call)
                personal_script.asks("tasks", [#("action", "list")])
              }
            }
          _ -> {
            process.send(models, call)
            personal_script.says("The letter is sent.")
          }
        }
      },
      renew: fn() { personal_script.renewed },
    )
    |> with_board(requests, fn(call) {
      case string.contains(call.body, "\"list\"") {
        True -> Ok(#(200, listed))
        False -> Ok(#(200, done))
      }
    })
  let first =
    process.spawn_unlinked(fn() { personal_script.run(send, fake.launcher) })
  let assert Ok(Nil) = process.receive(waiting, 5000)
  process.kill(first)
  assert personal_script.run(send, fake.launcher) == turn.Answered

  assert list.count(personal_script.received(seen), fn(event) {
      event == "send-letter"
    })
    == 1
  let assert [done_call, list_call] = personal_script.received(requests)
  assert string.contains(done_call.body, "\"done\"")
  assert done_call.key != list_call.key
  let assert [resumed, last] = personal_script.received(models)
  assert last_message(resumed) == "task-a [done] Send the letter\n  To all"
  assert string.contains(last_message(last), "task-b [done] Report")
}
