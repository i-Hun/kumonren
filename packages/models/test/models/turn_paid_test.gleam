import envoy
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import model_routes
import models
import models/ports
import pog
import storage
import usage

const period = "2026-12"

const baseline =
  "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"call\",\"type\":\"function\",\"function\":{\"name\":\"call_tool\",\"arguments\":\"{}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"call\",\"content\":\"generic\"}]}"

type Outcome {
  Saved
  Interrupted
  Unsent
  Refused
}

fn exercise(outcome: Outcome) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("turn_paid"), url, 4)
  let assert Ok(started) = pog.start(config)
  let database = started.data
  let store = usage.postgres(database)
  let id = "projected-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) =
    usage.set_budget(store, account: id, period:, limit_micro: 100_000)
  let assert Ok(route) =
    models.route(
      name: "model",
      price_version: "v1",
      input_price: 1_000_000,
      output_price: 1_000_000,
      max_output_tokens: 100,
    )
  let assert Ok(policy) =
    models.retry_policy(
      max_attempts: 2,
      first_pause_ms: 1,
      send_ms: 1000,
      window_ms: 5000,
    )
  let inbox = process.new_subject()
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(inbox, request.input)
      let assert Ok(Some(budget)) = usage.budget(database, account: id, period:)
      let held = models.maximum_micro(route, request.input, 0)
      assert case outcome {
        // The refused send keeps its hold beside that of the next one.
        Refused -> budget.reserved_micro >= held
        Saved | Interrupted | Unsent -> budget.reserved_micro == held
      }
      case outcome {
        Refused ->
          case process.receive(sends, within: 0) {
            Error(Nil) -> {
              process.send(sends, Nil)
              Error(models.Interrupted(models.Refused(500, models.NotAsked)))
            }
            Ok(Nil) -> {
              process.send(sends, Nil)
              Ok(models.Answer("model", "reply", 10, 4, 0, 0))
            }
          }
        Saved -> Ok(models.Answer("model", "reply", 0, 0, 0, 0))
        Interrupted -> Error(models.Interrupted(models.Lost("invalid_reply")))
        Unsent -> Ok(models.Answer("model", "reply", 10, 4, 0, 0))
      }
    })
  let #(provider, _) = model_routes.observed(provider, database)
  let meter = model_routes.passing_refused(models.meter(store), database)
  let complete = fn(input, meter, go_on) {
    models.complete_turn(
      meter,
      models.postgres(database),
      provider,
      policy,
      models.timer(),
      route,
      database:,
      spare: None,
      request_id: id,
      turn_id: id,
      account: id,
      period:,
      route: "model",
      input:,
      image: fn(_) { Error(models.unknown_image) },
      turn_limit_micro: 100_000,
      turn_request_limit: 2,
      show: None,
      go_on:,
    )
  }
  let assert Ok(projected) =
    models.turn_input(baseline, [#("call", "a transient synthetic diagnostic")])
  let assert Ok(different) =
    models.turn_input(baseline, [#("call", "different transient diagnostic")])
  let assert Ok(plain) = models.turn_input(baseline, [])
  let assert Ok(changed) = models.turn_input(baseline <> " ", [])
  let run = fn(input) { complete(input, meter, fn() { True }) }
  let maximum = models.maximum_micro(route, models.turn_outbound(projected), 0)
  case outcome {
    Saved -> {
      let assert Ok(answer) = run(projected)
      assert answer.billing == models.Held(maximum, models.NoUsage)
      assert process.receive(inbox, within: 0)
        == Ok(models.turn_outbound(projected))
      assert run(projected) == Ok(answer)
      assert run(plain) == Ok(answer)
      assert run(changed) == Error(models.RequestIdReused)
      assert run(different) == Error(models.RequestIdReused)
    }
    Interrupted -> {
      assert run(projected) == Error(models.OutcomeUnknown("invalid_reply", []))
      assert process.receive(inbox, within: 0)
        == Ok(models.turn_outbound(projected))
      assert run(plain) == Error(models.AlreadyRequested)
      assert run(changed) == Error(models.RequestIdReused)
      assert run(different) == Error(models.RequestIdReused)
    }
    Refused -> {
      let assert Ok(answer) = run(projected)
      assert answer.retries == ["http_500"]
      assert process.receive(inbox, within: 0)
        == Ok(models.turn_outbound(projected))
      assert process.receive(inbox, within: 0)
        == Ok(models.turn_outbound(projected))
      let assert Ok(replayed) = run(plain)
      assert replayed.output == answer.output
      assert run(changed) == Error(models.RequestIdReused)
      assert run(different) == Error(models.RequestIdReused)
    }
    Unsent -> {
      let stopped =
        ports.Meter(..meter, mark_sent: fn(_, _) {
          Error(ports.MeterUnavailable)
        })
      assert complete(projected, stopped, fn() { True })
        == Error(models.MeterUnavailable)
      assert complete(plain, meter, fn() { False })
        == Error(models.AlreadyRequested)
      let assert Ok(Some(budget)) = usage.budget(database, account: id, period:)
      assert budget.reserved_micro == maximum
      assert run(changed) == Error(models.RequestIdReused)
      assert run(different) == Error(models.RequestIdReused)
      let assert Ok(answer) = run(plain)
      assert answer.retries == ["released"]
      assert process.receive(inbox, within: 0) == Ok(baseline)
    }
  }
  assert process.receive(inbox, within: 0) == Error(Nil)
  process.send_exit(started.pid)
}

pub fn saved_projection_replays_from_baseline_test() -> Nil {
  exercise(Saved)
}

pub fn occupied_projection_does_not_send_baseline_test() -> Nil {
  exercise(Interrupted)
}

pub fn refused_projection_replays_the_second_attempt_from_baseline_test() -> Nil {
  exercise(Refused)
}

pub fn unsent_projection_releases_only_before_an_allowed_fresh_send_test() -> Nil {
  exercise(Unsent)
}
