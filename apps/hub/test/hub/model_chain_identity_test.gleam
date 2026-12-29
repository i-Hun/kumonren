//// An id once used for a model stays that model's, and a send with an unknown
//// outcome ends the chain.

import gleam/erlang/process
import gleam/list
import gleam/option
import hub/model_chain_support as chain
import hub/support

/// The turn parks on three refusals; after the reset the owner has changed the
/// backups and only the second of them answers.
fn parked_then_changed(change: fn(String, String) -> List(String)) -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(6000)),
    #("b", chain.Limited(6000)),
    #("c", chain.Limited(6000)),
  ])
  let assert [a, b, c] = world.names
  assert chain.ask(world, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.sent(world) == [a, b, c]
  let assert #(200, _) =
    support.call(
      world.context,
      world.turn,
      world.turn.token,
      "wait",
      "wait",
      [],
    )
  chain.choose(database, option.Some(a), change(b, c))
  process.sleep(6100)
  let recovered =
    chain.hub_with(
      database,
      world.names,
      [
        #("a", chain.Limited(60_000)),
        #("b", chain.Answers),
        #("c", chain.Answers),
      ],
      world.sends,
    )
  let #(_, claim) =
    support.claim_until(recovered, "Compare " <> world.session, 100)
  let resumed =
    chain.World(
      ..world,
      context: recovered,
      turn: support.Turn(..world.turn, token: support.text_of(claim, "token")),
    )
  let assert #(200, _) = chain.ask(resumed, "model-1")
  assert chain.sent(resumed) == [a, c]
}

pub fn reordered_backups_finish_a_parked_turn_test() -> Nil {
  parked_then_changed(fn(b, c) { [c, b] })
}

pub fn a_removed_backup_leaves_the_other_to_finish_test() -> Nil {
  parked_then_changed(fn(_, c) { [c] })
}

pub fn an_unknown_outcome_never_passes_to_another_model_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Lost),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  let #(status, _) = chain.ask(world, "model-1")
  assert status != 200
  assert chain.sent(world) == [a]
  // Past the longest send: the repeat finds the first one abandoned.
  process.sleep(6100)
  let restarted =
    chain.hub_with(
      database,
      world.names,
      [#("a", chain.Limited(1000)), #("b", chain.Answers)],
      world.sends,
    )
  let again = chain.World(..world, context: restarted)
  let #(refused, _) = chain.ask(again, "model-1")
  assert refused != 200
  assert chain.sent(again) == [a]
  // A later repeat keeps to it too.
  process.sleep(1100)
  let _ = chain.ask(again, "model-1")
  assert !list.contains(chain.sent(again), b)
}

pub fn clearing_every_backup_lets_the_primary_finish_a_parked_turn_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(6000)),
    #("b", chain.Limited(6000)),
  ])
  let assert [a, b] = world.names
  assert chain.ask(world, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.sent(world) == [a, b]
  let assert #(200, _) =
    support.call(
      world.context,
      world.turn,
      world.turn.token,
      "wait",
      "wait",
      [],
    )
  chain.choose(database, option.Some(a), [])
  process.sleep(6100)
  let recovered =
    chain.hub_with(
      database,
      world.names,
      [#("a", chain.Answers), #("b", chain.Answers)],
      world.sends,
    )
  let #(_, claim) =
    support.claim_until(recovered, "Compare " <> world.session, 100)
  let resumed =
    chain.World(
      ..world,
      context: recovered,
      turn: support.Turn(..world.turn, token: support.text_of(claim, "token")),
    )
  let assert #(200, _) = chain.ask(resumed, "model-1")
  assert chain.sent(resumed) == [a]
}

pub fn a_saved_answer_of_a_backup_outlives_the_backups_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(60_000)),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  let #(status, first) = chain.ask(world, "model-1")
  assert status == 200
  assert chain.sent(world) == [a, b]
  chain.choose(database, option.Some(a), [])
  assert chain.ask(world, "model-1") == #(200, first)
  assert chain.sent(world) == []
}
