//// An engine can send what its predecessor reserved without making another
//// reservation. The send binds the new claim to that input.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/support.{type Turn}
import models
import usage

const original = "{\"messages\":[]}"

const changed = "{\"messages\":[{\"role\":\"user\",\"content\":\"changed\"}]}"

fn ask(context: Context, turn: Turn, input: String) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body_with(context.model, input),
  )
}

fn reserve(context: Context, payer: String, id: String) -> Nil {
  let assert Ok(usage.Done) =
    usage.reserve(
      usage.postgres(context.database),
      request_id: id,
      turn_id: payer,
      account: context.account,
      period: context.period,
      route: context.model,
      request_digest: models.request_digest(context.route, original),
      price_version: "test-1",
      maximum_micro: models.maximum_micro(context.route, original, 0),
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      shares: [],
    )
  Nil
}

fn replace(context: Context, first: Turn, marker: String) -> Turn {
  let assert #(200, _) =
    support.call(context, first, first.token, "release", "release", [])
  let #(next, _) = split.take(context, marker)
  assert next.id == first.id
  next
}

fn take_over(
  context: Context,
  first: Turn,
  payer: String,
  marker: String,
) -> Nil {
  let id = first.id <> "/model-1"
  reserve(context, payer, id)
  let next = replace(context, first, marker)

  let sends = process.new_subject()
  let lost =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      Error(models.Interrupted(models.Lost("closed")))
    })
  let context = Context(..context, provider: Some(lost))
  assert ask(context, next, original)
    == #(502, "{\"error\":\"outcome_unknown\"}")
  assert process.receive(sends, 0) == Ok(id)
  assert ask(context, next, changed) == #(409, "{\"error\":\"claim_lost\"}")
  assert process.receive(sends, 0) == Error(Nil)
  assert usage.has_reservation(context.database, id <> "/2") == Ok(False)
}

pub fn sending_an_inherited_reservation_pins_the_input_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, option.None)
  support.drain(context)
  let session = support.fresh("session")
  let first = support.claimed(context, session)
  take_over(context, first, first.id, session)
}

pub fn an_inherited_send_on_the_leads_budget_pins_the_workers_input_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let assert [part, _] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(worker, _) = split.take(world.context, part.instructions)
  take_over(world.context, worker, lead.turn.id, part.instructions)
}

pub fn reverting_the_input_cannot_bypass_the_current_claims_lost_send_test() -> Nil {
  use database <- support.with_database
  use sent <- list.each([False, True])
  let sends = process.new_subject()
  let lost =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      Error(models.Interrupted(models.Lost("closed")))
    })
  let context = support.hub(database, Some(lost))
  let session = support.fresh("session")
  let first = support.claimed(context, session)
  let id = first.id <> "/model-1"
  reserve(context, first.id, id)
  case sent {
    True -> {
      let assert Ok(Nil) =
        usage.mark_sent(usage.postgres(database), request_id: id)
      Nil
    }
    False -> Nil
  }

  let second = replace(context, first, session)
  assert ask(context, second, changed)
    == #(502, "{\"error\":\"outcome_unknown\"}")
  assert ask(context, second, original) == #(409, "{\"error\":\"claim_lost\"}")
  assert process.receive(sends, 0) == Ok(id <> "/2")
  assert process.receive(sends, 0) == Error(Nil)
  assert usage.has_reservation(database, id <> "/3") == Ok(False)
  let assert Ok([attempt]) = usage.series_reservations(database, [id <> "/2"])
  assert attempt.state == "sent"
  let held =
    models.maximum_micro(context.route, original, 0)
    + models.maximum_micro(context.route, changed, 0)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(0, held))])
}

pub fn the_paid_attempt_precedes_permission_to_send_the_first_input_test() -> Nil {
  use database <- support.with_database
  use sent <- list.each([True, False])
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  let session = support.fresh("session")
  let first = support.claimed(context, session)
  let id = first.id <> "/model-1"
  reserve(context, first.id, id)
  case sent {
    True -> {
      let assert Ok(Nil) =
        usage.mark_sent(usage.postgres(database), request_id: id)
      Nil
    }
    False -> Nil
  }
  let second = replace(context, first, session)
  let assert #(200, answer) = ask(context, second, changed)
  assert process.receive(sends, 0) == Ok(id <> "/2")
  let last = replace(context, second, session)
  assert ask(context, last, original) == #(200, answer)
  assert process.receive(sends, 0) == Error(Nil)
  let assert Ok([held, paid]) = usage.attempts(database, first.id, id)
  assert held.cost_micro == None
  assert paid.cost_micro == Some(120)
}

fn repriced(context: Context) -> Context {
  let assert Ok(route) =
    models.route(support.model, "test-2", 3_000_000, 4_000_000, 1000)
  Context(..context, route:, answer_route: route)
}

pub fn a_paid_answer_keeps_the_charge_of_its_original_tariff_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  let session = support.fresh("session")
  let first = support.claimed(context, session)
  let assert #(200, answer) = ask(context, first, original)
  assert json.parse(answer, decode.at(["charged_micro"], decode.int)) == Ok(120)
  let next = replace(context, first, session)
  assert ask(repriced(context), next, changed) == #(200, answer)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(120, 0))])
  assert support.count(sends) == 1
}

pub fn a_saved_but_unsettled_answer_cannot_be_charged_at_the_new_price_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  let session = support.fresh("session")
  let first = support.claimed(context, session)
  // Reuse the provider's exact answer, including usable token counts, but
  // stop the first step between saving it and settling its charge.
  let assert #(200, _) =
    support.call(
      context,
      first,
      first.token,
      "model-calls",
      "model-2",
      support.model_body(support.model),
    )
  let assert Ok(Some(answer)) = context.answers.find(first.id <> "/model-2")
  let id = first.id <> "/model-1"
  reserve(context, first.id, id)
  let assert Ok(Nil) = usage.mark_sent(usage.postgres(database), request_id: id)
  let assert Ok(Nil) = context.answers.save(id, answer)
  let maximum = models.maximum_micro(context.route, original, 0)
  let next = replace(context, first, session)
  let assert #(200, body) = ask(repriced(context), next, original)
  assert json.parse(body, decode.at(["held_micro"], decode.int)) == Ok(maximum)
  assert context.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(120, maximum))])
  assert support.count(sends) == 1
}
