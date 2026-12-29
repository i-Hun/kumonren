//// Why a route of a chain is passed over without a send.

import gleam/erlang/process
import gleam/list
import hub/context.{Context}
import hub/model_chain_support as chain
import hub/model_setting.{type Model}
import hub/support
import models

/// Changes the second model of the chain.
fn second(world: chain.World, change: fn(Model) -> List(Model)) -> chain.World {
  let assert [_, name, ..] = world.names
  let additional =
    list.flat_map(world.context.additional_models, fn(model) {
      case model.model == name {
        True -> change(model)
        False -> [model]
      }
    })
  chain.World(
    ..world,
    context: Context(..world.context, additional_models: additional),
  )
}

fn skips_the_second(change: fn(Model) -> List(Model), reason: String) -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(60_000)),
    #("b", chain.Answers),
    #("c", chain.Answers),
  ])
  let world = second(world, change)
  let assert [a, b, c] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a, c]
  assert chain.reasons(world, "model-1") == [#(a, "quota"), #(b, reason)]
}

pub fn a_model_that_left_the_catalogue_is_skipped_test() -> Nil {
  skips_the_second(fn(_) { [] }, "not_in_catalogue")
}

pub fn a_backup_with_a_smaller_window_is_skipped_test() -> Nil {
  skips_the_second(
    fn(model) { [model_setting.Model(..model, input_tokens: 1)] },
    "context_too_large",
  )
}

pub fn a_backup_the_turn_cannot_pay_is_skipped_test() -> Nil {
  skips_the_second(
    fn(model) { [model_setting.Model(..model, turn_limit_micro: 1)] },
    "price",
  )
}

/// A backup of a turn's chain repeats inside the window of a turn, which is
/// longer than the one its settings give every caller.
pub fn a_backup_repeats_a_timeout_inside_the_window_of_a_turn_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(60_000)),
    #("b", chain.Answers),
  ])
  let assert [_, b] = world.names
  let first = process.new_subject()
  process.send(first, Nil)
  let late =
    models.provider(fn(_) {
      case process.receive(first, 0) {
        Ok(Nil) -> Error(models.Interrupted(models.Lost("timeout")))
        Error(Nil) ->
          Ok(models.Answer(
            b,
            "{\"content\":\"done\",\"tool_calls\":[]}",
            100,
            10,
            0,
            0,
          ))
      }
    })
  // A second send of this length ends inside 1820 s, not inside 620 s.
  let assert Ok(long) = models.retry_policy(2, 1, 620_000, 620_000)
  let slow =
    second(world, fn(model) {
      [model_setting.Model(..model, retry: long, provider: late)]
    })
  assert chain.ask(slow, "model-1").0 == 200
}

/// The page of a proxy proves no refusal, so the backup is not asked and no
/// route cools.
pub fn an_error_page_of_the_primary_never_reaches_a_backup_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, _] = world.names
  let page =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Unproven(429, models.AskedMs(60_000))))
    })
  let additional =
    list.map(world.context.additional_models, fn(model) {
      case model.model == a {
        True -> model_setting.Model(..model, provider: page)
        False -> model
      }
    })
  let proxied =
    chain.World(
      ..world,
      context: Context(..world.context, additional_models: additional),
    )
  // Its wait is a minute, so the turn sleeps instead of holding the request.
  assert chain.ask(proxied, "model-1")
    == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.sent(proxied) == []
  assert chain.reasons(proxied, "model-1") == []
}

pub fn a_backup_with_no_time_left_is_skipped_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(60_000)),
    #("b", chain.Answers),
  ])
  // The backup's one send is longer than the whole window of the request.
  let assert Ok(long) = models.retry_policy(1, 1, 1_900_000, 1_900_000)
  let brief =
    second(world, fn(model) { [model_setting.Model(..model, retry: long)] })
  assert chain.ask(brief, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  let assert [a, b] = world.names
  assert chain.sent(brief) == [a]
  assert chain.reasons(brief, "model-1") == [#(a, "quota"), #(b, "no_time")]
}
