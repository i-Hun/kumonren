//// Waiting for a reset with the request limit of the usual turn.

import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import hub/model_chain_support as chain
import hub/support
import model_routes
import pog
import usage

/// The routes cool for a second, so every send repeats in place.
pub fn three_refusing_routes_finish_the_turn_within_the_usual_limits_test() -> Nil {
  use database <- support.with_database
  let refusing = [
    #("a", chain.Limited(1000)),
    #("b", chain.Limited(1000)),
    #("c", chain.Limited(1000)),
  ]
  use world <- chain.world(database, refusing)
  let world =
    chain.World(
      ..world,
      context: chain.hub_retrying(
        database,
        world.names,
        refusing,
        world.sends,
        3,
        12,
      ),
    )
  let assert [a, b, _] = world.names
  assert chain.ask(world, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  let assert Ok(used) = usage.turn_used(database, world.turn.id, "")
  assert used.1 == 9
  let assert #(200, _) =
    support.call(
      world.context,
      world.turn,
      world.turn.token,
      "wait",
      "wait",
      [],
    )
  process.sleep(1200)
  // The first route still refuses; the second answers again.
  let recovered =
    chain.hub_retrying(
      database,
      world.names,
      [
        #("a", chain.Limited(1000)),
        #("b", chain.Answers),
        #("c", chain.Answers),
      ],
      world.sends,
      3,
      12,
    )
  let #(_, claim) =
    support.claim_until(recovered, "Compare " <> world.session, 100)
  let resumed =
    chain.World(
      ..world,
      context: recovered,
      turn: support.Turn(..world.turn, token: support.text_of(claim, "token")),
    )
  let _ = chain.sent(resumed)
  let assert #(200, _) = chain.ask(resumed, "model-1")
  // One probe of the route that cooled, not another series.
  assert chain.sent(resumed) == [a, b]
  let assert Ok(used) = usage.turn_used(database, world.turn.id, "")
  assert used.1 == 11
  let assert Ok(None) = model_routes.parked(database, world.turn.id)
  Nil
}

/// Three models behind one key, with the request limit of the usual turn.
fn behind_one_key(world: chain.World, says: List(chain.Says)) -> chain.World {
  let routes = list.map(says, fn(says) { #("shared", says) })
  chain.World(
    ..world,
    context: chain.hub_retrying(
      world.database,
      world.names,
      routes,
      world.sends,
      3,
      12,
    ),
  )
}

const refusing = [chain.Limited(1000), chain.Limited(1000), chain.Limited(1000)]

/// The wait of a spent key costs one send, however many models are behind it.
pub fn a_spent_key_waits_all_its_resumes_within_the_usual_limits_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
    #("c", chain.Answers),
  ])
  let world = behind_one_key(world, refusing)
  let codes =
    list.map(list.repeat(Nil, 9), fn(_) {
      let answer = chain.ask(world, "model-1")
      process.sleep(1200)
      answer
    })
  let cooling = #(409, "{\"error\":\"models_cooling\"}")
  assert list.take(codes, 8) == list.repeat(cooling, 8)
  assert list.last(codes) == Ok(#(409, "{\"error\":\"models_exhausted\"}"))
  let assert [a, b, c] = world.names
  let sends = chain.drain(world.sends, []) |> list.reverse
  assert list.take(sends, 3) == [a, b, c]
  assert list.length(sends) == 11
}

/// If each model has a limit of its own after all, the one that is free again
/// gets its turn, although the first still refuses.
pub fn the_probes_of_a_spent_key_go_round_its_models_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
    #("c", chain.Answers),
  ])
  let assert [a, b, c] = world.names
  let spent = behind_one_key(world, refusing)
  assert chain.ask(spent, "model-1").0 == 409
  assert chain.sent(spent) == [a, b, c]
  let limited = chain.Limited(1000)
  let recovered = behind_one_key(world, [limited, limited, chain.Answers])
  process.sleep(1200)
  assert chain.ask(recovered, "model-1").0 == 409
  assert chain.sent(recovered) == [a]
  process.sleep(1200)
  assert chain.ask(recovered, "model-1").0 == 409
  assert chain.sent(recovered) == [b]
  process.sleep(1200)
  assert chain.ask(recovered, "model-1").0 == 200
  assert chain.sent(recovered) == [c]
  // The key answers, so its first model is preferred again.
  process.sleep(1200)
  let healthy =
    behind_one_key(world, [chain.Answers, chain.Answers, chain.Answers])
  assert chain.ask(healthy, "model-2").0 == 200
  assert chain.sent(healthy) == [a]
}

/// Lets the time of the cooldowns of these keys pass.
fn pass(database: pog.Connection, name: String, seconds: Int) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update models.cooldown set until_at = until_at - $2 * interval '1 second'
       where quota like '%' || $1",
    )
    |> pog.parameter(pog.text(name))
    |> pog.parameter(pog.int(seconds))
    |> pog.execute(database)
  Nil
}

/// One model behind the key has spent its day. The others have not, so they
/// wait for its refusal no longer than a minute.
pub fn a_long_limit_of_one_model_does_not_hold_the_others_of_its_key_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
    #("c", chain.Answers),
  ])
  let assert [a, b, c] = world.names
  let spent = behind_one_key(world, refusing)
  assert chain.ask(spent, "model-1").0 == 409
  assert chain.sent(spent) == [a, b, c]
  process.sleep(1200)
  let recovered =
    behind_one_key(world, [
      chain.Limited(86_400_000),
      chain.Answers,
      chain.Answers,
    ])
  assert chain.ask(recovered, "model-1").0 == 409
  assert chain.sent(recovered) == [a]
  // The key is named after its first model.
  pass(database, a, 61)
  assert chain.ask(recovered, "model-1").0 == 200
  assert chain.sent(recovered) == [b]
}
