//// What the routes of one request share: its time, and the credential of a
//// gateway in front of several models.

import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import hub/context.{Context}
import hub/model_chain
import hub/model_chain_support as chain
import hub/model_choice
import hub/model_setting
import hub/support
import identity
import models

/// Refuses after `ms`, as a server that is overloaded.
fn slow(world: chain.World, name: String, ms: Int) -> models.Provider {
  models.provider(fn(_) {
    process.send(world.sends, name)
    process.sleep(ms)
    Error(models.Interrupted(models.Refused(503, models.NotAsked)))
  })
}

pub fn a_backup_repeats_only_in_the_time_that_the_primary_left_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  // The request has 3.6 s. The primary takes 0.9 s of them, and a third send of
  // the backup would fit only a window of its own.
  let assert Ok(once) = models.retry_policy(1, 1, 1000, 3600)
  let assert Ok(thrice) = models.retry_policy(3, 1, 1000, 3600)
  let additional =
    list.map(world.context.additional_models, fn(model) {
      let retry = case model.model == a {
        True -> once
        False -> thrice
      }
      model_setting.Model(
        ..model,
        retry:,
        provider: slow(world, model.model, 900),
      )
    })
  let catalogue = Context(..world.context, additional_models: additional)
  let assert option.Some(context) = model_choice.scoped(catalogue, a)
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token: world.turn.token,
      turn_id: world.turn.id,
    )
  let ask =
    model_chain.ask(
      catalogue,
      context,
      grant,
      grant.turn_id,
      grant.turn_id <> "/window",
      "{\"messages\":[{\"role\":\"user\",\"content\":\"Hello\"}]}",
      None,
      fn(_) { Error(models.unknown_image) },
      fn(scoped) { scoped.route },
    )
  let assert Error(model_chain.Cooling(_)) =
    model_chain.complete(context, model_chain.Chain([b]), ask)
  assert chain.drain(world.sends, []) |> list.reverse == [a, b, b]
}

/// A gateway serves several models under one key, and limits each of them.
pub fn a_limited_model_does_not_cool_the_others_of_its_gateway_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("shared", chain.Limited(60_000)),
    #("shared", chain.Answers),
  ])
  let assert [a, b] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a, b]
  assert chain.reasons(world, "model-1") == [#(a, "quota")]
  // The next request passes over the limited model only.
  let assert #(200, _) = chain.ask(world, "model-2")
  assert chain.sent(world) == [b]
  assert chain.reasons(world, "model-2") == [#(a, "cooling")]
}

/// If the limit is of the key after all, one send of each model finds out. The
/// first one does not repeat in place while another is there to ask.
pub fn a_spent_key_is_tried_once_for_each_other_model_test() -> Nil {
  use database <- support.with_database
  let routes = [
    #("shared", chain.Limited(1000)),
    #("shared", chain.Limited(1000)),
    #("c", chain.Answers),
  ]
  use world <- chain.world(database, routes)
  let world =
    chain.World(
      ..world,
      context: chain.hub_retrying(
        database,
        world.names,
        routes,
        world.sends,
        3,
        12,
      ),
    )
  let assert [a, b, c] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.drain(world.sends, []) |> list.reverse == [a, b, c]
  assert chain.reasons(world, "model-1") == [#(a, "quota"), #(b, "quota")]
}
