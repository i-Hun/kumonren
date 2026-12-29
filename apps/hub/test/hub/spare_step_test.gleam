//// A model that stood in for the one of the turn is named to the person also
//// when it made only a step before the answer: while the turn goes on, when it
//// has ended and in an offline replay.

import agent_loop
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/answer
import hub/answer_note
import hub/budget_setting
import hub/context.{type Context, Context}
import hub/history_wire
import hub/model_chain_support as chain
import hub/model_setting
import hub/model_setting_test
import hub/replay
import hub/replay/run
import hub/replay_examples
import hub/support.{type Turn}
import models
import sessions

const step =
  "{\"content\":\"\",\"reasoning\":\"\",\"tool_calls\":[{\"id\":\"a\",\"name\":\"read\",\"arguments\":\"{}\"}]}"

const last = "{\"content\":\"done\",\"reasoning\":\"\",\"tool_calls\":[]}"

/// The first reply calls a tool, the second one is the answer. The refused
/// replies get no answer from this model.
fn scripted(name: String, refused: List(String)) -> models.Provider {
  use request <- models.provider
  let number = case string.contains(request.request_id, "/model-1") {
    True -> "1"
    False -> "2"
  }
  case list.contains(refused, number), number {
    True, _ -> Error(models.Interrupted(models.Refused(429, models.AskedMs(1))))
    False, "1" -> Ok(models.Answer(name, step, 100, 10, 0, 0))
    False, _ -> Ok(models.Answer(name, last, 100, 10, 0, 0))
  }
}

fn metadata(model: String, position: Int) -> json.Json {
  let text = case position {
    0 ->
      "{\"kind\":\"opening\",\"profile\":\"personal\",\"reports\":[],\"model\":\""
      <> model
      <> "\",\"request_limit\":3,\"context_window\":0,\"max_output_tokens\":0,\"tools\":[{\"name\":\"read\",\"description\":\"Read\",\"parameters\":\"{}\",\"exclusive\":false}]}"
    2 ->
      "{\"kind\":\"completion\",\"number\":1,\"max_output_tokens\":0,\"finish\":\"tool_use\"}"
    3 -> "{\"kind\":\"record\"}"
    4 ->
      "{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"a\",\"outcome\":\"returned\"}]}"
    _ ->
      "{\"kind\":\"completion\",\"number\":2,\"max_output_tokens\":0,\"finish\":\"stop\"}"
  }
  let assert Ok(meta) = json.parse(text, answer.tree_decoder())
  meta
}

/// Plays the turn as the engine does and gives the conversation as it was
/// before the answer.
fn played(
  context: Context,
  turn: Turn,
  model: String,
  session: String,
) -> String {
  let send = fn(action, key, body) {
    let assert #(200, body) =
      support.call(context, turn, turn.token, action, key, body)
    body
  }
  let live = process.new_subject()
  let record = fn(position, entries, _) {
    let events =
      list.map(entries, fn(entry) {
        history.Recorded(0, replay_examples.event(entry))
      })
    send("events", "journal-" <> int.to_string(position), [
      #("events", history_wire.journal(events)),
      #("replay", metadata(model, position)),
    ])
    Ok(Nil)
  }
  let opening = [
    agent_loop.said(agent_loop.system_message("rules")),
    agent_loop.said(agent_loop.user_message("task")),
  ]
  let Ok(Nil) = record(0, opening, [])
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        let input =
          "{\"messages\":"
          <> agent_loop.messages_json(request.messages)
          <> ",\"tools\":"
          <> agent_loop.tools_json(request.tools)
          <> "}"
        let key = "model-" <> int.to_string(request.number)
        send("model-calls", key, support.model_body_with(model, input))
        case request.number {
          1 -> {
            let call = agent_loop.tool_call("a", "read", "{}")
            Ok(agent_loop.completion("", "", [call], agent_loop.tool_use))
          }
          _ -> Ok(agent_loop.completion("done", "", [], agent_loop.stopped))
        }
      },
      execute: fn(_) {
        let assert #(200, body) = support.read(context, session)
        process.send(live, body)
        // A refused model of a chain is asked again after a second at least.
        process.sleep(1100)
        [agent_loop.returned("a", "read")]
      },
      record:,
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  let tools = [agent_loop.shared_tool("read", "Read", json.object([]))]
  let settings = agent_loop.turn_config(tools, 3, 0, 0)
  let result = agent_loop.run_turn(ports, settings, opening)
  assert result.end == agent_loop.TurnFinished("done")
  send("finish", "finish", [
    #("answer", json.string("{\"text\":\"done\"}")),
    #("private_draft", json.string("")),
  ])
  let assert Ok(body) = process.receive(live, 0)
  body
}

/// What the person sees of `model`, which made only the first step or, with
/// `answered`, only the answer.
fn named(
  context: Context,
  turn: Turn,
  session: String,
  live: String,
  model: String,
  answered: Bool,
) -> Nil {
  let #(line, kind) = case answered {
    True -> #("Answered by ", "spare")
    False -> #("A step of this answer was made by ", "spare_step")
  }
  let call = fn(spare) {
    "\"model\":\"" <> model <> "\",\"outcome\":\"answered\",\"spare\":" <> spare
  }
  assert string.contains(live, call("true")) == !answered
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, call("true"))
  assert string.contains(
    body,
    "\"kind\":\"" <> kind <> "\",\"model\":\"" <> model <> "\"",
  )
  let assert [sessions.Done(stored, _)] = support.states(context, session)
  assert answer.personal(answer_note.present(stored))
    == Ok(line <> model <> " (spare model).\n\ndone")
  // The conversation goes on with the words of the model alone.
  assert answer_note.original(stored) == "{\"text\":\"done\"}"
  assert replay.saved(context.database, turn.id) == Ok(run.Finished)
}

pub fn the_spare_is_named_for_a_middle_step_test() -> Nil {
  use database <- support.with_database
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let primary = scripted(support.model, ["1"])
  let session = support.fresh("spare-step")
  let turn = support.claimed(support.hub(database, Some(primary)), session)
  let assert Ok(retry) = models.retry_policy(1, 1, 1000, 620_000)
  let spare = model_setting.Model(..other, provider: scripted("local", []))
  let context =
    Context(
      ..context.build(database, config, Some(primary)),
      additional_models: [spare],
      retry:,
    )
  let live = played(context, turn, support.model, session)
  named(context, turn, session, live, "local", False)
}

/// A chain of the person has no spare of the operator.
fn with_chain(refused: List(String), answered: Bool) -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  let additional =
    list.map(world.context.additional_models, fn(model) {
      let refused = case model.model == a {
        True -> refused
        False -> []
      }
      let provider = scripted(model.model, refused)
      model_setting.Model(..model, provider:)
    })
  let context = Context(..world.context, additional_models: additional)
  let live = played(context, world.turn, a, world.session)
  named(context, world.turn, world.session, live, b, answered)
}

pub fn a_backup_of_a_chain_is_named_for_the_answer_test() -> Nil {
  with_chain(["2"], True)
}

pub fn a_backup_of_a_chain_is_named_for_a_middle_step_test() -> Nil {
  with_chain(["1"], False)
}

pub fn a_turn_of_its_own_model_names_nobody_test() -> Nil {
  use database <- support.with_database
  let assert Ok(config) = model_setting_test.fast([])
  let primary = scripted(support.model, [])
  let assert Ok(Nil) = budget_setting.write(database, config)
  let session = support.fresh("own")
  let turn = support.claimed(support.hub(database, Some(primary)), session)
  let context = context.build(database, config, Some(primary))
  let live = played(context, turn, support.model, session)
  assert !string.contains(live, "\"spare\":true")
  let assert [sessions.Done(stored, _)] = support.states(context, session)
  assert stored == "{\"text\":\"done\"}"
}
