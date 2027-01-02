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
import gleam/option.{Some}
import gleam/string

const listed =
  "{\"models\":[\"m\",\"studio\"],\"tasks\":[{\"id\":\"task-a\",\"title\":\"Send the letter\",\"body\":\"To all\",\"status\":\"running\",\"parts\":[],\"model\":\"studio\",\"model_source\":\"setting\",\"revision\":2},{\"id\":\"task-b\",\"title\":\"Report\",\"status\":\"done\",\"parts\":[\"task-c\",\"task-d\"],\"model\":\"m\",\"model_source\":\"chat\",\"revision\":1}]}"

const done =
  "{\"task\":{\"id\":\"task-a\",\"title\":\"Send the letter\",\"body\":\"To all\",\"status\":\"done\",\"parts\":[],\"model\":\"m\",\"model_source\":\"card\",\"revision\":1}}"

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
  ask_with(
    profile,
    list.map(arguments, fn(arg) { #(arg.0, json.string(arg.1)) }),
    answer,
  )
}

fn ask_with(
  profile: model_profile.ModelProfile,
  arguments: List(#(String, json.Json)),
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
          "model-1" -> personal_script.asks_with("tasks", arguments)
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
  let text = last_message(second)
  assert string.contains(text, "Allowed models: m, studio")
  assert string.contains(text, "This chat: m")
  assert string.contains(text, "task-a [running] Send the letter")
  assert string.contains(text, "model: studio (setting), revision: 2")
  assert string.contains(text, "Do not work on this task in this chat")
  assert string.contains(text, "\n  To all")
  assert string.contains(text, "task-b [done] Report (parts: task-c, task-d)")
  assert string.contains(text, "model: m (chat), revision: 1")
}

pub fn every_field_of_a_call_reaches_the_hub_test() -> Nil {
  let arguments = [
    #("action", "add"),
    #("task", "task-a"),
    #("title", "Part"),
    #("body", "Text"),
    #("part_of", "task-b"),
    #("model", "studio"),
    #("check_command", "make test"),
    #("done_when", "green"),
  ]
  let #(requests, models) = ask(Guided, arguments, Ok(#(200, done)))
  let assert [request] = requests
  assert request.body
    == "{\"action\":\"add\",\"task\":\"task-a\",\"title\":\"Part\",\"body\":\"Text\",\"part_of\":\"task-b\",\"check_command\":\"make test\",\"done_when\":\"green\",\"model\":\"studio\"}"
  let assert [_, second] = models
  assert string.contains(last_message(second), "model: m (card), revision: 1")
}

pub fn the_chat_hands_a_linked_card_to_the_agent_instead_of_starting_it_test() -> Nil {
  let fields = [
    #("action", json.string("add")),
    #("title", json.string("Write report")),
    #("assignee", json.string("agent")),
    #("waits_for", json.array(["task-a", "task-b"], json.string)),
  ]
  let reply =
    "{\"task\":{\"id\":\"report\",\"title\":\"Write report\",\"assignee\":\"agent\",\"status\":\"todo\",\"parts\":[\"task-a\",\"task-b\"],\"model\":\"m\",\"model_source\":\"chat\",\"revision\":0}}"
  let #(requests, models) = ask_with(Free, fields, Ok(#(200, reply)))
  let assert [request] = requests
  let assert Ok(who) =
    json.parse(request.body, decode.at(["assignee"], decode.string))
  assert who == "agent"
  assert json.parse(
      request.body,
      decode.at(["waits_for"], decode.list(decode.string)),
    )
    == Ok(["task-a", "task-b"])
  let assert [_, followup] = models
  let text = last_message(followup)
  assert string.contains(text, "assignee: agent")
  assert string.contains(text, "task-a, task-b")
}

pub fn a_chat_can_read_the_thread_and_results_of_a_card_test() -> Nil {
  let arguments = [#("action", "read"), #("task", "report")]
  let reply =
    "{\"task\":{\"id\":\"report\",\"title\":\"Report\",\"assignee\":\"agent\",\"status\":\"blocked\",\"block\":{\"note\":\"Missing May\"},\"parts\":[],\"model\":\"m\",\"model_source\":\"chat\",\"revision\":2},\"comments\":[{\"kind\":\"person\",\"author\":\"me\",\"text\":\"Use April\"}],\"attempts\":[{\"revision\":1,\"result\":\"Checked totals\",\"note\":\"Need an export\",\"answer\":\"sent_back\",\"files\":[{\"name\":\"totals.csv\",\"id\":\"file42\",\"turn_id\":\"t2\",\"conversation\":\"card\",\"bytes\":125}]}]}"
  let #(_, models) = ask(Guided, arguments, Ok(#(200, reply)))
  let assert [_, followup] = models
  let answer = last_message(followup)
  list.each(
    [
      "Missing May", "person", "Use April", "Checked totals", "Need an export",
      "sent_back", "totals.csv", "file42", "t2",
    ],
    fn(value) {
      assert string.contains(answer, value)
    },
  )
}

pub fn a_card_run_hands_off_with_an_ordinary_final_answer_test() -> Nil {
  use answer <- list.each(["Checked totals", "Blocked: No access"])
  let seen = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let hub =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says(answer) },
      renew: fn() { personal_script.renewed },
    )
  let send = fn(request) {
    case fake_hub.action(request) {
      "model-calls" | "finish" | "tasks" -> process.send(requests, request)
      _ -> Nil
    }
    hub(request)
  }
  let assert Some(disk) = personal_script.claimed.sandbox
  let work =
    hub_client.Turn(
      ..personal_script.claimed,
      question: "Personal card: report",
      sandbox: Some(hub_client.Sandbox(..disk, home: hub_client.OneTurn)),
      tools: ["task_comment", "ask", "card_blocked"],
    )
  assert turn.run_with(
      send,
      fn(_) { fake.launcher },
      work,
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
    == turn.Answered
  let assert [model, finish] = personal_script.received(requests)
  assert string.contains(model.body, "card_blocked")
  assert !string.contains(model.body, "Blocked: ")
  let assert Ok(sent) =
    json.parse(finish.body, decode.at(["answer"], decode.string))
  assert json.parse(sent, decode.at(["text"], decode.string)) == Ok(answer)
}

pub fn a_plan_and_a_revision_checked_clear_reach_the_hub_test() -> Nil {
  let cards = [
    json.object([#("title", json.string("One"))]),
    json.object([
      #("title", json.string("Two")),
      #("body", json.string("Check")),
    ]),
  ]
  let plan = [
    #("action", json.string("plan")),
    #("model", json.string("studio")),
    #("cards", json.preprocessed_array(cards)),
  ]
  let clear = [
    #("action", json.string("model")),
    #("task", json.string("task-a")),
    #("model", json.null()),
    #("revision", json.int(2)),
  ]
  use fields <- list.each([plan, clear])
  let #(requests, _) = ask_with(Guided, fields, Ok(#(200, listed)))
  let assert [request] = requests
  assert json.parse(request.body, decode.dynamic)
    == json.parse(json.to_string(json.object(fields)), decode.dynamic)
}

pub fn an_empty_board_and_a_refusal_are_read_by_the_model_test() -> Nil {
  let arguments = [#("action", "list")]
  let empty = "{\"tasks\":[],\"models\":[\"m\"]}"
  let #(_, models) = ask(Free, arguments, Ok(#(200, empty)))
  let assert [_, second] = models
  assert string.contains(last_message(second), "the board has no tasks")
  assert string.contains(last_message(second), "Allowed models: m")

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
  assert string.contains(first.body, "only in a chat with its model")
  assert string.contains(last_message(second), "already_running")
  assert string.contains(last_message(second), "Do not start it again")
  let refusal = Ok(#(409, "{\"error\":\"task_model_mismatch\"}"))
  let #(_, models) = ask(Free, arguments, refusal)
  let assert [_, second] = models
  assert string.contains(last_message(second), "a chat with the task's model")
}

/// What only the person decides is not done another way.
pub fn a_decision_of_the_person_is_asked_for_test() -> Nil {
  let arguments = [
    #("action", "answer"),
    #("task", "task-a"),
    #("body", "December"),
  ]
  let refusal = Ok(#(409, "{\"error\":\"ask_the_person\"}"))
  let #(sent, models) = ask(Free, arguments, refusal)
  let assert [_, second] = models
  assert string.contains(last_message(second), "ask_the_person")
  assert string.contains(last_message(second), "ask them in your reply")
  let assert [call] = sent
  assert string.contains(call.body, "December")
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
  assert string.contains(last_message(resumed), "task-a [done] Send the letter")
  assert string.contains(last_message(last), "task-b [done] Report")
}

pub fn a_priority_is_sent_and_read_back_test() -> Nil {
  let urgent =
    "{\"task\":{\"id\":\"task-a\",\"title\":\"Send the letter\",\"status\":\"ready\",\"parts\":[],\"priority\":\"urgent\",\"model\":\"m\",\"model_source\":\"card\",\"revision\":1}}"
  let #(requests, models) =
    ask(
      Free,
      [#("action", "priority"), #("task", "task-a"), #("priority", "urgent")],
      Ok(#(200, urgent)),
    )
  let assert [request] = requests
  assert request.body
    == "{\"action\":\"priority\",\"task\":\"task-a\",\"priority\":\"urgent\"}"
  let assert [_, second] = models
  assert string.contains(last_message(second), "[priority: urgent]")
}

pub fn the_files_of_a_card_are_asked_for_and_listed_test() -> Nil {
  let attached =
    "{\"task\":{\"id\":\"task-a\",\"title\":\"Send the letter\",\"status\":\"ready\",\"parts\":[],\"model\":\"m\",\"model_source\":\"card\",\"revision\":1},\"files\":[{\"id\":\"f1\",\"name\":\"notes.txt\",\"bytes\":5}]}"
  let #(requests, models) =
    ask(
      Free,
      [#("action", "attach"), #("task", "task-a"), #("file", "f0")],
      Ok(#(200, attached)),
    )
  let assert [request] = requests
  assert request.body
    == "{\"action\":\"attach\",\"task\":\"task-a\",\"file\":\"f0\"}"
  let assert [_, second] = models
  assert string.contains(
    last_message(second),
    "File: notes.txt (5 bytes, id: f1)",
  )
}
