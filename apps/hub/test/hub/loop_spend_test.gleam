//// Loop money is enforced before a provider receives a request.

import autonomy_store
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/autonomy
import hub/context.{type Context, Context}
import hub/send_support
import hub/support.{type Turn, Turn}
import hub/trigger_loop
import identity
import models
import person_autonomy
import sessions
import storage
import triggers
import usage
import usage_loop

const refused = #(409, "{\"error\":\"loop_spend_limit\"}")

fn running_loop(
  spend: Int,
  run: fn(Context, String, String, Int, Turn, Subject(String)) -> Nil,
) -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context =
    Context(..support.hub(database, Some(provider)), autonomy: autonomy.Full)
  let session = support.fresh("loop-spend")
  let opening = support.claimed(context, session)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    autonomy_store.set_conversation(
      tx,
      person: "local",
      session_id: session,
      value: Some(person_autonomy.Conversation(
        person_autonomy.Chosen(person_autonomy.Yolo),
        None,
      )),
    )
  }
  let args =
    json.object([
      #("action", json.string("add")),
      #("name", json.string(support.fresh("loop-spend"))),
      #("prompt", json.string("Check the order")),
      #(
        "loop",
        json.object([
          #("max_ticks", json.int(3)),
          #("spend_micro", json.int(spend)),
          #("interval_seconds", json.int(5)),
        ]),
      ),
    ])
  let scheduled =
    support.call(context, opening, opening.token, "send", "send-loop", [
      #("call_id", json.string("schedule-loop")),
      #("tool", json.string("schedule")),
      #("arguments", json.string(json.to_string(args))),
    ])
    |> send_support.content
  let assert "scheduled, id: " <> id = scheduled
  // A paid personal turn in the same conversation isn't part of this loop.
  let assert #(200, _) = ask(context, opening, "personal")
  assert support.count(sends) == 1
  finish(context, opening)
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let now = now + 2
  trigger_loop.pass(context, now:)
  let assert [_, tick] = entries(context, session)
  run(context, session, id, now, claim(context, tick), sends)
}

fn entries(context: Context, session_id: String) -> List(sessions.Entry) {
  let assert Ok(messages) = sessions.read_session(context.turns, session_id:)
  messages
}

fn claim(context: Context, message: sessions.Entry) -> Turn {
  let #(claim_key, body) = support.claim_until(context, message.text, 100)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn finish(context: Context, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "end", [
      #("answer", json.string("{\"text\":\"In transit\"}")),
      #("private_draft", json.string("")),
    ])
  Nil
}

fn ask(context: Context, turn: Turn, key: String) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    key,
    support.model_body(support.model),
  )
}

pub fn the_first_tick_cannot_buy_a_request_larger_than_the_loop_test() -> Nil {
  use context, session, id, now, turn, sends <- running_loop(1)
  assert ask(context, turn, "too-large") == refused
  assert process.receive(sends, 0) == Error(Nil)
  finish(context, turn)
  trigger_loop.pass(context, now: now + 1)
  trigger_loop.pass(context, now: now + 20)
  let assert [_, _] = entries(context, session)
  let assert Ok([_]) =
    triggers.history(context.database, person_id: "local", id:)
  Nil
}

fn after_rollover(
  context: Context,
  session: String,
  now: Int,
  first: Turn,
  sends: Subject(String),
) -> Turn {
  // Buy the first tick's request in a previous budget period. The ordinary
  // engine route below buys from the hub's current installation budget.
  let period = support.fresh("previous-period")
  let assert Ok(Nil) =
    usage.set_budget(
      usage.postgres(context.database),
      account: context.account,
      period:,
      limit_micro: 10_000,
    )
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token: first.token,
      turn_id: first.id,
    )
  let assert Some(provider) = context.provider
  let buy = fn() {
    models.complete(
      context.meter(grant, context.answer_route),
      context.answers,
      provider,
      context.retry,
      context.timer,
      context.route,
      spare: None,
      request_id: first.id <> "/once",
      turn_id: first.id,
      account: context.account,
      period:,
      route: context.model,
      input: "{\"messages\":[]}",
      image: fn(_) { Error(models.unknown_image) },
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      show: None,
      go_on: fn() { True },
    )
  }
  let assert Ok(models.Completion(billing: models.Charged(120), ..)) as answer =
    buy()
  assert buy() == answer
  assert support.count(sends) == 1
  assert usage.budget(context.database, context.account, period)
    == Ok(Some(usage.Budget(10_000, 0, 120)))
  finish(context, first)
  trigger_loop.pass(context, now: now + 1)
  trigger_loop.pass(context, now: now + 10)
  let assert [_, _, tick] = entries(context, session)
  claim(context, tick)
}

pub fn the_next_tick_can_use_what_the_first_left_after_rollover_test() -> Nil {
  use context, session, id, now, first, sends <- running_loop(3200)
  let next = after_rollover(context, session, now, first, sends)
  let used = fn() { usage_loop.used(context.database, id) }
  let provider =
    support.provider(sends, support.model, fn() {
      assert used() == Ok(3159)
    })
  let context = Context(..context, provider: Some(provider))
  let assert #(200, _) = ask(context, next, "fits")
  assert support.count(sends) == 1
  assert used() == Ok(240)
  finish(context, next)
  let assert Ok(True) =
    triggers.remove(context.database, person_id: "local", id:)
  Nil
}

pub fn the_next_tick_cannot_reserve_more_than_what_the_first_left_test() -> Nil {
  use context, session, id, now, first, sends <- running_loop(3100)
  let next = after_rollover(context, session, now, first, sends)
  assert ask(context, next, "does-not-fit") == refused
  assert process.receive(sends, 0) == Error(Nil)
  finish(context, next)
  trigger_loop.pass(context, now: now + 11)
  trigger_loop.pass(context, now: now + 30)
  let assert [_, _, _] = entries(context, session)
  let assert Ok([_, _]) =
    triggers.history(context.database, person_id: "local", id:)
  Nil
}

pub fn a_held_request_counts_but_its_replay_does_not_reserve_again_test() -> Nil {
  use context, _, _, _, turn, sends <- running_loop(3100)
  let entered = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      case request.request_id == turn.id <> "/held" {
        True -> {
          let release = process.new_subject()
          process.send(entered, release)
          let assert Ok(Nil) = process.receive(release, 2000)
          Nil
        }
        False -> Nil
      }
      Ok(models.Answer(
        model: support.model,
        output: "synthetic output",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let context = Context(..context, provider: Some(provider))
  let answer = process.new_subject()
  let _ =
    process.spawn(fn() { process.send(answer, ask(context, turn, "held")) })
  let assert Ok(release) = process.receive(entered, 1000)
  let replay = ask(context, turn, "held")
  let another = ask(context, turn, "more")
  process.send(release, Nil)
  let assert Ok(#(200, _)) = process.receive(answer, 1000)
  assert replay == #(409, "{\"error\":\"already_requested\"}")
  assert another == refused
  assert support.count(sends) == 1
  finish(context, turn)
}
