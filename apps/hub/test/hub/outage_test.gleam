//// A provider that cannot be reached for a while does not end the turn: it
//// sleeps and asks again, longer each time.

import gleam/erlang/process.{type Subject}
import gleam/float
import gleam/list
import gleam/option.{None, Some}
import gleam/time/duration
import gleam/time/timestamp
import hub/context.{type Context}
import hub/model_chain_support as chain
import hub/model_setting
import hub/support.{type Turn}
import model_routes
import models
import pog
import sessions

fn failing(
  database: pog.Connection,
  sends: Subject(String),
  failure: models.Failure,
) -> Context {
  let provider =
    models.provider(fn(_) {
      process.send(sends, "sent")
      Error(models.Interrupted(failure))
    })
  let assert Ok(retry) = models.retry_policy(3, 1, 1000, 620_000)
  context.Context(
    ..support.hub(database, Some(provider)),
    retry:,
    turn_request_limit: 100,
  )
}

fn ask(context: Context, turn: Turn) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body(support.model),
  )
}

/// As if the time of the sleep had passed.
fn wake(database: pog.Connection, turn: Turn) -> Nil {
  let assert Ok(_) = model_routes.park(database, turn.id, 1)
  process.sleep(20)
}

fn end(context: Context, session: String, turn: Turn) -> Nil {
  let assert Ok(_) = sessions.stop_turn(context.turns, session, turn.id)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "end", [])
  Nil
}

fn count(sends: Subject(String), found: Int) -> Int {
  case process.receive(sends, 0) {
    Ok(_) -> count(sends, found + 1)
    Error(Nil) -> found
  }
}

const cooling = #(409, "{\"error\":\"models_cooling\"}")

pub fn a_turn_sleeps_through_an_unreachable_provider_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let down = failing(database, sends, models.NotConnected)
  let session = support.fresh("down")
  let turn = support.claimed(down, session)
  assert ask(down, turn) == cooling
  assert count(sends, 0) == 3
  let assert Ok(Some(_)) = model_routes.parked(database, turn.id)
  wake(database, turn)
  let healthy = support.provider(sends, support.model, fn() { Nil })
  let up = context.Context(..down, provider: Some(healthy))
  let assert #(200, _) = ask(up, turn)
  assert count(sends, 0) == 1
  assert model_routes.parked(database, turn.id) == Ok(None)
  end(up, session, turn)
}

pub fn a_busy_or_broken_provider_puts_the_turn_to_sleep_test() -> Nil {
  use database <- support.with_database
  use failure <- list.each([
    models.Refused(503, models.NotAsked),
    models.Refused(429, models.NotAsked),
  ])
  let down = failing(database, process.new_subject(), failure)
  let session = support.fresh("busy")
  let turn = support.claimed(down, session)
  assert ask(down, turn) == cooling
  end(down, session, turn)
}

/// How long the turn still sleeps, in whole seconds.
fn sleeps(database: pog.Connection, turn: Turn) -> Int {
  let assert Ok(Some(until)) = model_routes.parked(database, turn.id)
  let assert Ok(until) = timestamp.parse_rfc3339(until)
  timestamp.difference(timestamp.system_time(), until)
  |> duration.to_seconds
  |> float.round
}

/// Asks, sleeps and wakes with every route warm again, once for each length.
fn sleeps_for(
  database: pog.Connection,
  turn: Turn,
  routes: List(String),
  lengths: List(Int),
  asked: fn() -> #(Int, String),
) -> Nil {
  use length <- list.each(lengths)
  assert asked() == cooling
  let slept = sleeps(database, turn)
  assert slept >= length - 5 && slept <= length + 1
  wake(database, turn)
  list.each(routes, expire_cooldowns(database, _))
}

/// As if the cooldowns of a route and of its credential had run out.
fn expire_cooldowns(database: pog.Connection, name: String) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update models.cooldown set until_at = clock_timestamp()
       where quota in ('route:' || $1, 'quota:' || $1)",
    )
    |> pog.parameter(pog.text(name))
    |> pog.execute(database)
  Nil
}

const without_backup = [
  #(models.NotConnected, [30, 120, 600]),
  #(models.Refused(429, models.NotAsked), [30, 120, 600]),
  #(models.Refused(503, models.NotAsked), [30, 120, 600]),
]

pub fn every_sleep_of_an_outage_is_longer_test() -> Nil {
  use database <- support.with_database
  use #(failure, lengths) <- list.each(without_backup)
  let down = failing(database, process.new_subject(), failure)
  let session = support.fresh("longer")
  let turn = support.claimed(down, session)
  sleeps_for(database, turn, [down.model], lengths, fn() { ask(down, turn) })
  end(down, session, turn)
}

/// A lost send may still be answered: the sleep ends after it is given up.
pub fn a_lost_send_is_given_up_before_the_turn_wakes_test() -> Nil {
  use database <- support.with_database
  let down = failing(database, process.new_subject(), models.Lost("connection"))
  let assert Ok(retry) = models.retry_policy(3, 1, 300_000, 620_000)
  let down = context.Context(..down, retry:)
  let session = support.fresh("lost")
  let turn = support.claimed(down, session)
  assert ask(down, turn) == cooling
  assert sleeps(database, turn) * 1000 >= model_routes.abandoned_after_ms(retry)
  end(down, session, turn)
}

pub fn an_outage_that_does_not_end_fails_the_turn_test() -> Nil {
  use database <- support.with_database
  let down = failing(database, process.new_subject(), models.NotConnected)
  let session = support.fresh("gone")
  let turn = support.claimed(down, session)
  list.each(list.repeat(Nil, 8), fn(_) {
    assert ask(down, turn) == cooling
    wake(database, turn)
  })
  assert ask(down, turn) == #(409, "{\"error\":\"models_exhausted\"}")
  end(down, session, turn)
}

/// A refusal of the request itself, and an answer that took too long, would
/// only be bought again.
pub fn no_sleep_for_what_a_wait_does_not_mend_test() -> Nil {
  use database <- support.with_database
  use failure <- list.each([
    models.Refused(401, models.NotAsked),
    models.Lost("timeout"),
  ])
  let down = failing(database, process.new_subject(), failure)
  let session = support.fresh("final")
  let turn = support.claimed(down, session)
  assert ask(down, turn) != cooling
  assert model_routes.parked(database, turn.id) == Ok(None)
  end(down, session, turn)
}

pub fn every_sleep_of_an_outage_with_a_backup_is_longer_test() -> Nil {
  use database <- support.with_database
  // A refusal cools a route for a minute, which is the least such a turn sleeps.
  use #(failure, lengths) <- list.each([
    #(models.NotConnected, [30, 120, 600]),
    #(models.Refused(429, models.NotAsked), [60, 120, 600]),
    #(models.Refused(503, models.NotAsked), [60, 120, 600]),
  ])
  use world <- chain.world(database, [
    #("a", chain.Unreachable),
    #("b", chain.Unreachable),
  ])
  let down = failing(database, world.sends, failure)
  let assert Some(provider) = down.provider
  let context =
    context.Context(
      ..world.context,
      provider: Some(provider),
      additional_models: list.map(world.context.additional_models, fn(model) {
        model_setting.Model(..model, provider:)
      }),
    )
  let world = chain.World(..world, context:)
  sleeps_for(database, world.turn, world.names, lengths, fn() {
    chain.ask(world, "model-1")
  })
  end(context, world.session, world.turn)
}
