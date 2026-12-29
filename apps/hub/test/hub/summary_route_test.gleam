//// Only a paid summary can cross to the compaction model, not the next reply.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/handoff
import hub/history_wire
import hub/model_setting
import hub/model_setting_test
import hub/support.{type Turn}
import hub/team_board_support.{type World, World} as board
import models
import task_models
import usage
import usage_requests

fn choose(world: World, name: String) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      "team/" <> world.team,
      "compaction",
      Some(name),
      support.fresh("change"),
    )
  Nil
}

fn routes(world: World, sent: process.Subject(#(String, String))) -> World {
  let provider = fn(name) {
    models.provider(fn(request) {
      process.send(sent, #(name, request.input))
      let output = "{\"content\":\"Blue\",\"tool_calls\":[]}"
      Ok(models.Answer(name, output, 100, 10, 0, 0))
    })
  }
  let assert Ok(config) = model_setting_test.fast([])
  let assert [local] = config.additional_models
  let context =
    Context(
      ..world.context,
      input_tokens: 3000,
      provider: Some(provider(support.model)),
      additional_models: [
        model_setting.Model(..local, provider: provider("local")),
      ],
    )
  choose(world, "local")
  World(..world, context:)
}

fn charged_once(world: World, turn: Turn, key: String) -> Nil {
  assert usage_requests.operations(world.database, "team/" <> world.team)
    == Ok([
      usage_requests.Operation(
        turn.id <> "/" <> key,
        "compaction",
        "compaction",
        "local",
        Some("local"),
        Some(340),
        0,
      ),
    ])
}

fn record(
  context: Context,
  turn: Turn,
  messages: List(history.Message),
) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("row"), [
      #("events", history_wire.messages(messages)),
    ])
  Nil
}

fn open(world: World, session: String, text: String) -> Turn {
  let url =
    "/api/v1/teams/" <> world.team <> "/sessions/" <> session <> "/messages"
  let assert #(202, _) =
    board.post(world, url, support.fresh("message"), [
      #("text", json.string(text)),
      #("model", json.string(support.model)),
    ])
  let #(turn, _) = board.engine_takes(world, text)
  record(world.context, turn, [history.System("Rules"), history.User(text)])
  turn
}

fn plan(context: Context, turn: Turn) -> String {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "context", "prepare", [
      #("tools_bytes", json.int(100)),
    ])
  body
}

pub fn a_session_summary_is_paid_at_its_own_price_then_chat_resumes_test() -> Nil {
  session_summary(460, string.repeat("why ", 180))
}

pub fn a_larger_compactor_can_read_an_exchange_that_chat_cannot_fit_test() -> Nil {
  session_summary(1100, "Why now?")
}

fn session_summary(repetitions: Int, question: String) -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  let context = world.context
  let session = support.fresh("session")
  let first = open(world, session, support.fresh("colour"))
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", repetitions)))])
  board.complete(world, first, json.to_string(answer))
  let turn = open(world, session, question)
  assert support.text_of(plan(context, turn), "state") == "summarize"
  let pay = fn(context, model) {
    support.call(context, turn, turn.token, "model-calls", "summary--1-100", [
      #("model", json.string(model)),
      #("tools_bytes", json.int(100)),
    ])
  }
  assert pay(context, "local").0 == 403
  let assert #(200, receipt) = pay(context, support.model)
  let assert Ok(#("local", input)) = process.receive(sent, 0)
  assert string.contains(input, "blue ")
  assert !string.contains(input, "private draft")
  assert !string.contains(input, question)
  assert !string.contains(input, "\"tools\"")
  assert context.turn_costs([turn.id])
    == Ok([#(turn.id, usage.TurnCost(340, 0))])
  choose(world, support.model)
  assert pay(context, support.model) == #(200, receipt)
  charged_once(world, turn, "summary--1-100")
  let revoked = Context(..context, additional_models: [])
  assert pay(revoked, support.model)
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert support.text_of(plan(context, turn), "state") == "ready"
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    )
  let assert Ok(#(ordinary, _)) = process.receive(sent, 0)
  assert ordinary == support.model
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn a_summary_refused_for_good_says_the_model_is_unavailable_test() -> Nil {
  use world <- board.with_world
  let world = routes(world, process.new_subject())
  let rejecting =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(401, models.NotAsked)))
    })
  let assert [local] = world.context.additional_models
  let context =
    Context(..world.context, additional_models: [
      model_setting.Model(..local, provider: rejecting),
    ])
  let world = World(..world, context:)
  let session = support.fresh("session")
  let first = open(world, session, support.fresh("colour"))
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", 1100)))])
  board.complete(world, first, json.to_string(answer))
  let turn = open(world, session, "Why now?")
  assert support.text_of(plan(context, turn), "state") == "summarize"
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "summary--1-100",
      [
        #("model", json.string(support.model)),
        #("tools_bytes", json.int(100)),
      ],
    )
    == #(409, "{\"error\":\"model_unavailable\"}")
}

pub fn a_refusing_compactor_moves_to_its_backup_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  let assert Ok(config) =
    model_setting_test.fast([
      #("KUMONREN_ADDITIONAL_MODELS", "FAST,WIDE"),
      ..model_setting_test.settings("WIDE", "wide")
    ])
  let assert Ok(wide) =
    list.find(config.additional_models, fn(model) { model.model == "wide" })
  let refusing =
    models.provider(fn(_) {
      process.send(sent, #("refused", ""))
      Error(models.Interrupted(models.Refused(429, models.AskedMs(1000))))
    })
  let healthy =
    models.provider(fn(_) {
      process.send(sent, #("wide", ""))
      Ok(models.Answer(
        "wide",
        "{\"content\":\"Blue\",\"tool_calls\":[]}",
        100,
        10,
        0,
        0,
      ))
    })
  let assert [local] = world.context.additional_models
  let context =
    Context(..world.context, additional_models: [
      model_setting.Model(..local, provider: refusing),
      // Another credential and a window the cut fits.
      model_setting.Model(
        ..wide,
        provider: healthy,
        quota: "wide-credential",
        input_tokens: 30_000,
      ),
    ])
  let world = World(..world, context:)
  let assert Ok(_) =
    task_models.configure_backups(
      world.database,
      "team/" <> world.team,
      "compaction",
      ["wide"],
      support.fresh("backups"),
    )
  let session = support.fresh("session")
  let first = open(world, session, support.fresh("colour"))
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", 1100)))])
  board.complete(world, first, json.to_string(answer))
  let turn = open(world, session, "Why now?")
  assert support.text_of(plan(context, turn), "state") == "summarize"
  let assert #(200, _) =
    support.call(context, turn, turn.token, "model-calls", "summary--1-100", [
      #("model", json.string(support.model)),
      #("tools_bytes", json.int(100)),
    ])
  let assert Ok(#("refused", _)) = process.receive(sent, 0)
  assert last_sent(sent, "refused") == "wide"
}

fn last_sent(
  sent: process.Subject(#(String, String)),
  found: String,
) -> String {
  case process.receive(sent, 0) {
    Ok(#(name, _)) -> last_sent(sent, name)
    Error(Nil) -> found
  }
}

pub fn another_route_gets_only_a_fitting_turn_slice_without_private_fields_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  let context = Context(..world.context, input_tokens: 15_000)
  let turn = open(world, support.fresh("chat"), support.fresh("task"))
  record(context, turn, [
    history.ModelReply(string.repeat("a", 6000), "secret reasoning", []),
    history.ModelReply(string.repeat("b", 6000), "", []),
    history.ModelReply(string.repeat("c", 5000), "", []),
  ])
  let body = plan(context, turn)
  let assert Ok(cut) = json.parse(body, decode.at(["through"], decode.int))
  assert cut == 3
  let assert Ok(tokens) =
    json.parse(body, decode.at(["summary_tokens"], decode.int))
  let assert Ok(events) =
    json.parse(
      body,
      decode.at(["source"], decode.list(history_wire.event_decoder())),
    )
  let source =
    list.map(events, fn(event) {
      let assert history.Said(message) = event
      message
    })
  let tools = "[\"secret schema\"" <> string.repeat(" ", 83) <> "]"
  let key = "summary-" <> int.to_string(cut)
  let input = handoff.cold(source, tokens, tools)
  let pay = fn(context, model, input) {
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body_with(model, input),
    )
  }
  choose(world, support.model)
  assert pay(context, "local", input).0 == 403
  assert pay(context, support.model, handoff.cold([], tokens, tools)).0 == 409
  assert pay(Context(..context, additional_models: []), support.model, input)
    == #(409, "{\"error\":\"model_unavailable\"}")
  let assert #(200, receipt) = pay(context, support.model, input)
  assert pay(context, support.model, input) == #(200, receipt)
  charged_once(world, turn, key)
  let assert Ok(#("local", paid)) = process.receive(sent, 0)
  assert string.code_unit_size(paid) + 1024 <= 10_000
  assert string.contains(paid, "aaaa")
  assert !string.contains(paid, "bbbb")
  assert !string.contains(paid, "secret")
  assert !string.contains(paid, "Handoff.")
  assert support.text_of(plan(context, turn), "state") == "ready"
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn ready_and_irreducible_prompts_do_not_need_a_compactor_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  choose(world, "retired")
  let ready = open(world, support.fresh("short"), "Short task")
  assert support.text_of(plan(world.context, ready), "state") == "ready"
  let large = open(world, support.fresh("long"), string.repeat("task ", 800))
  assert support.call(world.context, large, large.token, "context", "prepare", [
      #("tools_bytes", json.int(100)),
    ])
    == #(409, "{\"error\":\"context_too_large\"}")
  list.each([ready, large], fn(turn) {
    assert task_models.pinned(
        world.database,
        "team/" <> world.team,
        "compaction",
        turn.id,
      )
      == Ok(option.None)
  })
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn a_single_oversized_exchange_is_not_sent_to_either_provider_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  let context = Context(..world.context, input_tokens: 15_000)
  let turn = open(world, support.fresh("chat"), support.fresh("task"))
  record(context, turn, [
    history.ModelReply(string.repeat("x", 12_000), "", []),
    history.ModelReply(string.repeat("y", 4000), "", []),
  ])
  assert support.call(context, turn, turn.token, "context", "prepare", [
      #("tools_bytes", json.int(100)),
    ])
    == #(409, "{\"error\":\"context_too_large\"}")
  assert process.receive(sent, 0) == Error(Nil)
}
