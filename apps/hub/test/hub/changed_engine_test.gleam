//// A release changes the texts of an engine, so the engine that takes over a
//// turn cannot send the same last request again. The turn goes on all the same.

import agent_loop
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/maintenance
import hub/model_setting
import hub/model_setting_test
import hub/spending
import hub/support.{type Turn, Turn}
import hub/team_board_support as board
import models
import pog
import usage

const claim_lost = #(409, "{\"error\":\"claim_lost\"}")

/// The same request with this description of a tool.
fn ask(context: Context, turn: Turn, tool: String) -> #(Int, String) {
  let input =
    "{\"messages\":"
    <> agent_loop.messages_json([agent_loop.user_message("Go")])
    <> ",\"tools\":"
    <> agent_loop.tools_json([
      agent_loop.shared_tool("atlas.read", tool, json.object([])),
    ])
    <> "}"
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body_with(support.model, input),
  )
}

/// An engine on its way out gives its claim back and another one takes it.
fn replaced(context: Context, turn: Turn) -> Turn {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "release", "release", [])
  taken(context, turn)
}

fn taken(context: Context, turn: Turn) -> Turn {
  let key = support.fresh("claim")
  let assert #(200, body) = support.claim(context, key)
  assert support.text_of(body, "turn_id") == turn.id
  Turn(..turn, token: support.text_of(body, "token"), claim_key: key)
}

fn lost(sends: process.Subject(String)) -> models.Provider {
  models.provider(fn(request) {
    process.send(sends, request.request_id)
    Error(models.Interrupted(models.Lost("closed")))
  })
}

fn with_turn(
  provider: fn(process.Subject(String)) -> models.Provider,
  run: fn(pog.Connection, Context, Turn, process.Subject(String)) -> Nil,
) -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context = support.hub(database, Some(provider(sends)))
  support.drain(context)
  let turn = support.claimed(context, support.fresh("s"))
  run(database, context, turn, sends)
}

fn answering(sends: process.Subject(String)) -> models.Provider {
  support.provider(sends, support.model, fn() { Nil })
}

pub fn a_lost_request_of_an_earlier_engine_gives_way_to_a_new_one_test() -> Nil {
  use database, context, first, sends <- with_turn(lost)
  assert ask(context, first, "old") == #(502, "{\"error\":\"outcome_unknown\"}")
  let base = first.id <> "/model-1"
  assert process.receive(sends, 0) == Ok(base)
  // The claim that sent it may only repeat it. The next one is free.
  assert ask(context, first, "new") == claim_lost
  let next = taken(context, first)
  let context = Context(..context, provider: Some(answering(sends)))
  let assert #(200, answered) = ask(context, next, "new")
  assert process.receive(sends, 0) == Ok(base <> "/2")
  // A repeat finds the answer, and another text is refused again.
  assert ask(context, next, "new") == #(200, answered)
  assert ask(context, next, "newest") == claim_lost
  assert process.receive(sends, 0) == Error(Nil)
  // Both count: the lost one with the most that it may have cost.
  let assert Ok([held, paid]) = usage.attempts(database, first.id, base)
  assert held.cost_micro == None
  assert paid.cost_micro == Some(120)
  let assert Ok([#(_, usage.TurnCost(settled, maximum))]) =
    context.turn_costs([first.id])
  assert settled == 120
  assert maximum > 0
  assert usage.turn_used(database, first.id, "") == Ok(#(120 + maximum, 2))
}

pub fn a_late_answer_is_paid_without_replacing_the_new_answer_test() -> Nil {
  use database, context, first, sends <- with_turn(answering)
  let takeover = process.new_subject()
  let old =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      // Finish the new send while the first one is still in flight.
      let next = replaced(context, first)
      let assert #(200, answered) = ask(context, next, "new")
      assert support.text_of(answered, "output") == "synthetic output"
      process.send(takeover, #(next, answered))
      Ok(models.Answer(
        model: support.model,
        output: "late answer",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let outgoing = Context(..context, provider: Some(old))
  let assert #(200, _) = ask(outgoing, first, "old")
  let assert Ok(#(next, answered)) = process.receive(takeover, 0)
  let base = first.id <> "/model-1"
  assert process.receive(sends, 0) == Ok(base)
  assert process.receive(sends, 0) == Ok(base <> "/2")
  let assert Ok([earlier, later]) = usage.attempts(database, first.id, base)
  assert earlier.request_id == base
  assert earlier.cost_micro == Some(120)
  assert later.request_id == base <> "/2"
  assert later.cost_micro == Some(120)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(240, 0))])
  assert ask(context, next, "new") == #(200, answered)
  // Even an engine that goes back to the first wording gets the later attempt.
  let last = replaced(context, next)
  assert ask(context, last, "old") == #(200, answered)
  assert process.receive(sends, 0) == Error(Nil)
}

pub fn a_new_claim_cannot_resend_a_lost_projection_as_its_baseline_test() -> Nil {
  use _, context, first, sends <- with_turn(lost)
  let baseline =
    "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"call\",\"type\":\"function\",\"function\":{\"name\":\"call_tool\",\"arguments\":\"{}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"call\",\"content\":\"generic\"}]}"
  let diagnostic =
    json.object([
      #("call_id", json.string("call")),
      #("text", json.string("try a different id")),
    ])
  let request = fn(context: Context, turn: Turn, diagnostics) {
    support.call(context, turn, turn.token, "model-calls", "model-1", [
      #("tool_diagnostics", json.preprocessed_array(diagnostics)),
      ..support.model_body_with(support.model, baseline)
    ])
  }
  assert request(context, first, [diagnostic])
    == #(502, "{\"error\":\"outcome_unknown\"}")
  let next = replaced(context, first)
  let context = Context(..context, provider: Some(answering(sends)))
  assert request(context, next, [])
    == #(409, "{\"error\":\"already_requested\"}")
  assert process.receive(sends, 0) == Ok(first.id <> "/model-1")
  assert process.receive(sends, 0) == Error(Nil)
}

pub fn an_unknown_send_stays_held_until_the_operator_settles_it_test() -> Nil {
  use database, context, first, sends <- with_turn(lost)
  assert ask(context, first, "old") == #(502, "{\"error\":\"outcome_unknown\"}")
  let next = replaced(context, first)
  let context = Context(..context, provider: Some(answering(sends)))
  let assert #(200, answered) = ask(context, next, "new")
  let base = first.id <> "/model-1"
  assert process.receive(sends, 0) == Ok(base)
  assert process.receive(sends, 0) == Ok(base <> "/2")
  assert process.receive(sends, 0) == Error(Nil)

  // Sweeping unsent holds must not write off a possibly billed send.
  let assert Ok(Some(old)) = usage.reservation(database, base)
  assert old.maximum_micro > 0
  let held = Ok([#(first.id, usage.TurnCost(120, old.maximum_micro))])
  let assert Ok(_) = maintenance.release_unsent(database, older_than_seconds: 0)
  assert context.turn_costs([first.id]) == held

  let text = support.text_of(answered, "output")
  let answer = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) =
    support.call(context, next, next.token, "finish", "end", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("")),
    ])
  assert context.turn_costs([first.id]) == held
  let assert Ok(_) = maintenance.release_unsent(database, older_than_seconds: 0)
  assert context.turn_costs([first.id]) == held
  let assert Ok(_) =
    spending.settle(database, base, support.model, 100, 10, 120)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(240, 0))])
  let assert Ok([lost, paid]) = usage.attempts(database, first.id, base)
  assert lost.request_id == base
  assert lost.cost_micro == Some(120)
  assert paid.request_id == base <> "/2"
  assert paid.cost_micro == Some(120)
}

pub fn removing_a_paid_spare_does_not_reopen_the_primary_test() -> Nil {
  use database, context, first, sends <- with_turn(answering)
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let spare =
    model_setting.Model(
      ..other,
      provider: support.provider(sends, "local", fn() { Nil }),
    )
  let primary =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      Error(models.Interrupted(models.Refused(429, models.NotAsked)))
    })
  let assert Ok(retry) = models.retry_policy(1, 1, 1000, 620_000)
  let before =
    Context(
      ..context,
      additional_models: [spare],
      provider: Some(primary),
      retry:,
    )
  let assert #(200, answer) = ask(before, first, "old")
  let id = first.id <> "/model-1"
  assert process.receive(sends, 0) == Ok(id)
  assert process.receive(sends, 0) == Ok(id <> "/spare")
  let next = replaced(context, first)
  assert ask(before, next, "new") == #(200, answer)
  assert ask(context, next, "new")
    == #(409, "{\"error\":\"already_requested\"}")
  assert process.receive(sends, 0) == Error(Nil)
  assert usage.has_reservation(database, id <> "/2") == Ok(False)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(340, 0))])
}

pub fn each_new_engine_may_bring_its_own_text_test() -> Nil {
  use _, context, first, sends <- with_turn(lost)
  let last =
    list.fold(["a", "b", "c"], first, fn(turn, text) {
      assert ask(context, turn, text).0 == 502
      replaced(context, turn)
    })
  let context = Context(..context, provider: Some(answering(sends)))
  assert ask(context, last, "d").0 == 200
  assert support.count(sends) == 4
}

pub fn the_limit_of_requests_counts_the_lost_one_too_test() -> Nil {
  use _, context, first, sends <- with_turn(lost)
  let context = Context(..context, turn_request_limit: 1)
  assert ask(context, first, "old").0 == 502
  assert ask(context, replaced(context, first), "new")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert support.count(sends) == 1
}

/// Paid for, and the journal does not have it: it answers the same step of the
/// same journal.
pub fn a_finished_answer_of_an_earlier_engine_is_used_test() -> Nil {
  use _, context, first, sends <- with_turn(answering)
  let assert #(200, answered) = ask(context, first, "old")
  assert ask(context, first, "new") == claim_lost
  let next = taken(context, first)
  assert ask(context, next, "new") == #(200, answered)
  assert support.count(sends) == 1
}

/// The engine repeats its own request to a hub that came back with another
/// price: the reservation has the old one, and so the old digest.
pub fn a_hub_that_restarts_with_other_settings_keeps_the_turn_test() -> Nil {
  use _, context, first, sends <- with_turn(lost)
  assert ask(context, first, "same").0 == 502
  let assert Ok(route) = models.caching(context.route, 100_000, 1_250_000, True)
  let context = Context(..context, route:, provider: Some(answering(sends)))
  assert ask(context, first, "same") == claim_lost
  assert ask(context, taken(context, first), "same").0 == 200
  assert support.count(sends) == 2
}

/// The reservation stands in the journal of the lead, who pays. What counts is
/// the claim of the turn that asks.
pub fn a_part_of_a_split_goes_on_under_another_engine_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let sends = process.new_subject()
  let context = Context(..world.context, provider: Some(lost(sends)))
  split.splits(context, lead.turn, split.two())
  let #(worker, _) = split.take(context, "Do First")
  assert ask(context, worker, "old").0 == 502
  let assert #(200, _) =
    support.call(context, worker, worker.token, "release", "release", [])
  let #(next, _) = split.take(context, "Do First")
  assert next.id == worker.id
  let context = Context(..context, provider: Some(answering(sends)))
  assert ask(context, next, "new").0 == 200
  let base = worker.id <> "/model-1"
  assert process.receive(sends, 0) == Ok(base)
  assert process.receive(sends, 0) == Ok(base <> "/2")
  assert ask(context, next, "newest") == claim_lost
}
