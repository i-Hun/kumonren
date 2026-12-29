import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context
import hub/model_chain_support as chain
import hub/openapi_calls
import hub/support
import model_routes

pub fn the_primary_answers_and_nothing_is_skipped_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Answers),
    #("b", chain.Answers),
  ])
  let assert [a, _] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a]
  assert chain.reasons(world, "model-1") == []
}

pub fn a_shared_exhausted_quota_passes_to_the_second_backup_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("shared", chain.Limited(60_000)),
    #("shared", chain.Limited(60_000)),
    #("c", chain.Answers),
  ])
  let assert [a, b, c] = world.names
  let assert #(200, first) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a, b, c]
  assert chain.reasons(world, "model-1") == [#(a, "quota"), #(b, "quota")]
  // Asking again replays the saved answer of the backup.
  let assert #(200, again) = chain.ask(world, "model-1")
  assert again == first
  assert chain.sent(world) == []
  // The next request knows both cooldowns and asks neither.
  let assert #(200, _) = chain.ask(world, "model-2")
  assert chain.sent(world) == [c]
}

pub fn an_unreachable_model_and_a_limited_backup_reach_the_third_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Unreachable),
    #("b", chain.Limited(60_000)),
    #("c", chain.Answers),
  ])
  let assert [a, b, c] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a, b, c]
  assert chain.reasons(world, "model-1") == [#(a, "unavailable"), #(b, "quota")]
}

pub fn the_primary_is_preferred_again_after_its_reset_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(1000)),
    #("b", chain.Answers),
  ])
  let assert [a, b] = world.names
  let assert #(200, _) = chain.ask(world, "model-1")
  assert chain.sent(world) == [a, b]
  process.sleep(1100)
  let healthy =
    chain.World(
      ..world,
      context: chain.hub_with(
        database,
        world.names,
        [#("a", chain.Answers), #("b", chain.Answers)],
        world.sends,
      ),
    )
  let assert #(200, _) = chain.ask(healthy, "model-2")
  assert chain.sent(healthy) == [a]
}

pub fn an_exhausted_chain_parks_the_turn_and_resumes_after_restart_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(6000)),
    #("b", chain.Limited(60_000)),
  ])
  let assert [a, b] = world.names
  assert chain.ask(world, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.sent(world) == [a, b]
  // Both cool: another try sends nothing.
  assert chain.ask(world, "model-1") == #(409, "{\"error\":\"models_cooling\"}")
  assert chain.sent(world) == []
  let assert Ok(Some(_)) = model_routes.parked(database, world.turn.id)
  let assert #(200, _) =
    support.call(
      world.context,
      world.turn,
      world.turn.token,
      "wait",
      "wait",
      [],
    )
  // The person is told what the turn waits for, and until when.
  let assert #(200, conversation) =
    support.send(
      world.context,
      openapi_calls.get("/api/v1/sessions/" <> world.session),
    )
  assert string.contains(conversation, "\"models_resume_at\":\"")
  process.sleep(6100)
  let restarted =
    chain.hub_with(
      database,
      world.names,
      [#("a", chain.Answers), #("b", chain.Answers)],
      world.sends,
    )
  let #(_, claim) =
    support.claim_until(restarted, "Compare " <> world.session, 100)
  assert support.text_of(claim, "turn_id") == world.turn.id
  let resumed =
    chain.World(
      ..world,
      context: restarted,
      turn: support.Turn(..world.turn, token: support.text_of(claim, "token")),
    )
  let assert #(200, _) = chain.ask(resumed, "model-1")
  assert chain.sent(resumed) == [a]
  let assert Ok(None) = model_routes.parked(database, world.turn.id)
  Nil
}

pub fn a_chain_that_never_recovers_ends_with_its_reason_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Limited(3000)),
    #("b", chain.Limited(3000)),
  ])
  let roomy =
    chain.World(
      ..world,
      context: context.Context(
        ..world.context,
        turn_limit_micro: 900_000,
        turn_request_limit: 40,
      ),
    )
  let codes =
    list.map([1, 2, 3, 4, 5, 6, 7, 8, 9], fn(_) {
      let code = chain.ask(roomy, "model-1").1
      // A repeat before the reset waits again without counting or sending.
      assert chain.ask(roomy, "model-1").1 == code
      process.sleep(3100)
      code
    })
  assert list.first(codes) == Ok("{\"error\":\"models_cooling\"}")
  assert list.last(codes) == Ok("{\"error\":\"models_exhausted\"}")
  assert chain.drain(roomy.sends, []) |> list.length == 18
}

pub fn a_rejected_credential_is_not_switched_or_parked_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [
    #("a", chain.Rejects),
    #("b", chain.Answers),
  ])
  let assert [a, _] = world.names
  let #(status, body) = chain.ask(world, "model-1")
  assert status != 200
  assert string.contains(body, "error")
  assert chain.sent(world) == [a]
  let assert Ok(None) = model_routes.parked(database, world.turn.id)
  Nil
}
