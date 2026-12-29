//// A provider that asks to wait long is not sat out: the turn moves to a
//// backup model, or sleeps until the time.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import hub/claim_setting
import hub/context.{type Context}
import hub/model_chain_support as chain
import hub/model_setting
import hub/model_setting_test
import hub/support.{type Turn}
import model_routes
import models
import pog
import sessions

/// Longer than a turn waits between two sends, and short enough to sit out.
const long_ms = 11_000

pub fn a_long_wait_moves_to_the_backup_after_one_send_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  let context =
    chain.hub_retrying(
      database,
      world.names,
      [#("a", chain.Limited(long_ms)), #("b", chain.Answers)],
      world.sends,
      3,
      40,
    )
  let assert #(200, _) = chain.ask(chain.World(..world, context:), "model-1")
  assert chain.drain(world.sends, []) == [b, a]
}

fn single(
  database: pog.Connection,
  sends: Subject(String),
  says: chain.Says,
) -> Context {
  let provider = chain.provider("only", says, sends)
  let assert Ok(retry) = models.retry_policy(3, 1, 1000, 620_000)
  context.Context(..support.hub(database, Some(provider)), retry:)
}

/// A turn that a test leaves asleep would wake among the turns of others.
fn end(context: Context, session: String, turn: Turn) -> Nil {
  let assert Ok(_) = sessions.stop_turn(context.turns, session, turn.id)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "end", [])
  Nil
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

pub fn without_a_backup_the_turn_sleeps_and_then_asks_again_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let limited = single(database, sends, chain.Limited(long_ms))
  let session = support.fresh("asleep")
  let turn = support.claimed(limited, session)
  assert ask(limited, turn) == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.drain(sends, []) == ["only"]
  let assert Ok(Some(_)) = model_routes.parked(database, turn.id)
  process.sleep(long_ms + 100)
  // The refused send is passed over under its own id.
  let healthy = support.provider(sends, support.model, fn() { Nil })
  let context = context.Context(..limited, provider: Some(healthy))
  let assert #(200, _) = ask(context, turn)
  assert list.length(chain.drain(sends, [])) == 1
  assert model_routes.parked(database, turn.id) == Ok(None)
  end(context, session, turn)
}

/// A page of a proxy proves no refusal, so no other model is asked, but its
/// wait is not sat out either.
pub fn a_long_wait_of_an_error_page_puts_the_turn_to_sleep_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let page =
    models.provider(fn(_) {
      process.send(sends, "page")
      Error(models.Interrupted(models.Unproven(429, models.AskedMs(900_000))))
    })
  let limited =
    context.Context(..single(database, sends, chain.Lost), provider: Some(page))
  let session = support.fresh("page")
  let turn = support.claimed(limited, session)
  assert ask(limited, turn) == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.drain(sends, []) == ["page"]
  let assert Ok(Some(_)) = model_routes.parked(database, turn.id)
  end(limited, session, turn)
}

/// A claimed turn whose primary asks to wait long and whose spare fails as
/// `says`, or has no room after `requests` sends of the turn.
fn spared(
  database: pog.Connection,
  sends: Subject(String),
  says: chain.Says,
  requests: Int,
  run: fn(Context, Turn, String) -> Nil,
) -> Nil {
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let other =
    model_setting.Model(
      ..other,
      provider: chain.provider("spare", says, sends),
      turn_request_limit: requests,
    )
  let context =
    context.Context(
      ..single(database, sends, chain.Limited(long_ms)),
      additional_models: [other],
    )
  let session = support.fresh("spared")
  run(context, support.claimed(context, session), session)
}

/// A spare that cannot answer leaves the turn asleep, not failed: the primary
/// answers after its wait, and the spare is passed over.
pub fn a_rejecting_spare_leaves_the_turn_asleep_for_the_primary_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  use limited, turn, session <- spared(database, sends, chain.Rejects, 9)
  assert ask(limited, turn) == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.drain(sends, []) == ["spare", "only"]
  process.sleep(long_ms + 100)
  let healthy = support.provider(sends, support.model, fn() { Nil })
  let context = context.Context(..limited, provider: Some(healthy))
  let assert #(200, _) = ask(context, turn)
  assert list.length(chain.drain(sends, [])) == 1
  end(context, session, turn)
}

pub fn a_limited_or_unreachable_spare_leaves_the_turn_asleep_test() -> Nil {
  use database <- support.with_database
  use says <- list.each([chain.Limited(1), chain.Unreachable])
  let sends = process.new_subject()
  use context, turn, session <- spared(database, sends, says, 9)
  assert ask(context, turn) == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.drain(sends, []) == ["spare", "only"]
  end(context, session, turn)
}

pub fn a_spare_without_room_leaves_the_turn_asleep_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  use context, turn, session <- spared(database, sends, chain.Answers, 1)
  assert ask(context, turn) == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.drain(sends, []) == ["only"]
  end(context, session, turn)
}

/// The spare may have been paid for, so nothing else is sent.
pub fn a_lost_spare_ends_the_turn_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  use context, turn, session <- spared(database, sends, chain.Lost, 9)
  assert ask(context, turn) == #(502, "{\"error\":\"outcome_unknown\"}")
  assert chain.drain(sends, []) == ["spare", "only"]
  assert model_routes.parked(database, turn.id) == Ok(None)
  end(context, session, turn)
}

/// The watchdog gives a model request as long as the hub may spend on it.
pub fn the_watchdog_waits_for_the_whole_window_of_a_turn_test() -> Nil {
  let assert Ok(claims) = claim_setting.read(fn(_) { None })
  assert claims.stalls.model_seconds == 1820
}
