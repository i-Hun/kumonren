//// What ends a split before its executors answer: the shared limits, the
//// deadline, Stop and a right that is gone.

import api_keys
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support.{type Lead} as split
import hub/key_support
import hub/send_support
import hub/split_parts
import hub/split_task_test
import hub/support.{type Turn}
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import models
import usage

/// The most that one request of these tests may cost.
const maximum_micro = 3039

fn with_provider(world: World, request_limit: Int) -> World {
  let provider =
    models.provider(fn(_) {
      Ok(models.Answer(
        model: support.model,
        output: "synthetic output",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let context =
    Context(
      ..world.context,
      provider: Some(provider),
      turn_request_limit: request_limit,
    )
  World(..world, context:)
}

fn ask_model(context: Context, turn: Turn) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    support.fresh("model"),
    [
      #("model", json.string(support.model)),
      #("input", json.string("{\"messages\":[]}")),
    ],
  )
}

fn record(
  context: Context,
  turn: Turn,
  kind: String,
  extra: List(#(String, json.Json)),
) -> Nil {
  let event = json.object([#("kind", json.string(kind)), ..extra])
  let events = json.preprocessed_array([event])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("e"), [
      #("events", events),
    ])
  Nil
}

/// The launcher asks before it runs a command of this turn.
fn admit(context: Context, turn: Turn, claim: String) -> Int {
  let context = Context(..context, launcher_token: Some("launcher-token"))
  let request =
    support.post(
      "/internal/v1/sandbox-operations/admit",
      "launcher-token",
      support.fresh("k"),
      [
        #(
          "operation_id",
          json.string(bit_array.base16_encode(crypto.strong_random_bytes(16))),
        ),
        #("turn_id", json.string(turn.id)),
        #("token", json.string(turn.token)),
        #("sandbox", json.string(split.sandbox_name(claim))),
        #("action", json.string("command")),
      ],
    )
  support.send(context, request).0
}

/// The turn of the lead, taken again after both executors have answered.
fn answered(world: World, lead: Lead, a: Turn, b: Turn) -> Turn {
  split.finish(world.context, a, "One")
  split.finish(world.context, b, "Two")
  split_parts.pass(world.context)
  split.take(world.context, lead.title).0
}

pub fn lead_and_executor_charge_the_same_person_teams_and_budget_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let other = company_people.team_of(world.database, world.admin, world.bo.id)
  let shares = [
    "person/" <> world.bo.id,
    "team/" <> world.team,
    "team/" <> other,
  ]
  let budget = fn() {
    let assert Ok(Some(row)) =
      usage.budget(
        world.database,
        account: world.context.account,
        period: world.context.period,
      )
    row.settled_micro
  }
  let before = budget()
  let check = fn(count) {
    let charged = budget() - before
    assert charged > 0
    let assert Ok(spend) = usage.spend(world.database, usage.ByAccount)
    use share <- list.each(shares)
    let assert [row] = list.filter(spend, fn(row) { row.key == share })
    assert row.requests == count
    assert row.settled_micro == charged
  }
  let lead = split.lead_of_bo(world)
  let assert #(200, _) = ask_model(world.context, lead.turn)
  check(1)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  let assert #(200, _) = ask_model(world.context, a)
  check(2)
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(world.database),
      account: "team/" <> other,
      period: "month",
      limit_micro: Some(0),
    )
  assert ask_model(world.context, b)
    == #(409, "{\"error\":\"team_limit_reached\"}")
  check(2)
}

pub fn the_executors_spend_the_limit_of_the_lead_turn_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 4)
  let lead = split.lead(world)
  let assert #(200, _) = ask_model(world.context, lead.turn)
  let assert #(200, _) = ask_model(world.context, lead.turn)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  let assert #(200, _) = ask_model(world.context, a)
  // The status line of an executor shows what all of them used.
  record(world.context, a, "user", [#("text", json.string("task"))])
  record(world.context, a, "assistant", [
    #("text", json.string("I read")),
    #("reasoning", json.string("")),
    #("tool_calls", json.preprocessed_array([])),
  ])
  let assert #(200, copy) =
    support.call(world.context, a, a.token, "context", "context", [
      #("tools_bytes", json.int(0)),
    ])
  assert string.contains(copy, "Model requests: 3 of 3 used.")
  assert ask_model(world.context, b)
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  // One request is left for the lead to take the answers in.
  let assert #(200, _) = ask_model(world.context, answered(world, lead, a, b))
  // The lead's turn shows what all of them cost.
  let assert Ok([#(_, cost)]) = world.context.turn_costs([lead.turn.id])
  assert cost.settled_micro > 0
  // The executor's turn has no request of its own, so it is not in the answer.
  assert world.context.turn_costs([a.id]) == Ok([])
}

pub fn the_executors_leave_the_lead_money_for_the_answers_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  // Room for the largest request of the lead and the two longest answers,
  // and not a whole request of an executor on top.
  let route = world.context.route
  let answers =
    models.maximum_micro(route, string.repeat("x", 20_000), 0)
    - models.smallest_request_micro(route)
  let context =
    Context(..world.context, turn_limit_micro: 2 * maximum_micro + answers)
  let lead = split.lead(World(..world, context:))
  let assert #(200, _) = ask_model(context, lead.turn)
  let assert [first, second] as parts = split.two()
  split.splits(context, lead.turn, parts)
  let #(a, _) = split.take(context, first.title)
  let #(b, _) = split.take(context, second.title)
  assert ask_model(context, a) == #(409, "{\"error\":\"turn_limit_reached\"}")
  let assert #(200, _) =
    ask_model(context, answered(World(..world, context:), lead, a, b))
  Nil
}

pub fn separate_calls_leave_room_for_both_answers_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let route = world.context.route
  let room =
    models.maximum_micro(route, string.repeat("x", 20_000), 0)
    - models.smallest_request_micro(route)
  let context =
    Context(..world.context, turn_limit_micro: 2 * maximum_micro + room)
  let lead = split.lead(World(..world, context:))
  let assert #(200, _) = ask_model(context, lead.turn)
  let assert [first, second] = split.two()
  let work =
    string.replace(
      split.arguments([first], 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  let assert #(200, _) = split.named(context, lead.turn, "early", work)
  split.splits(context, lead.turn, [second])
  let #(a, _) = split.take(context, first.title)
  assert ask_model(context, a) == #(409, "{\"error\":\"turn_limit_reached\"}")
}

/// Interleave a second commitment after the route prepares the child's
/// request but before its meter enters the reservation transaction.
fn during_admission(requests: Int, commit: fn(Context, Turn) -> Nil) -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let context = Context(..world.context, turn_limit_micro: 18_000)
  let lead = split.lead(World(..world, context:)).turn
  let assert #(200, _) = ask_model(context, lead)
  let part = split.part(support.fresh("early"), "")
  let work =
    string.replace(
      split.arguments([part], 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  let assert #(200, _) = split.named(context, lead, "early", work)
  let #(worker, _) = split.take(context, part.title)
  let paused =
    Context(..context, meter: fn(grant, route, payer_headroom_micro) {
      commit(context, lead)
      context.meter(grant, route, payer_headroom_micro)
    })
  assert ask_model(paused, worker)
    == #(409, "{\"error\":\"turn_limit_reached\"}")
  assert usage.turn_used(context.database, lead.id, "")
    == Ok(#(120 * requests, requests))
}

pub fn a_split_committed_before_reservation_keeps_its_answer_room_test() -> Nil {
  use context, lead <- during_admission(1)
  let work =
    string.replace(
      split.arguments([split.part(support.fresh("later"), "")], 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  let assert #(200, _) = split.named(context, lead, "later", work)
  Nil
}

pub fn a_larger_lead_request_changes_an_executor_admission_test() -> Nil {
  use context, lead <- during_admission(2)
  let input =
    "{\"messages\":[{\"role\":\"user\",\"content\":\""
    <> string.repeat("x", 4000)
    <> "\"}]}"
  let assert #(200, _) =
    support.call(context, lead, lead.token, "model-calls", "large", [
      #("model", json.string(support.model)),
      #("input", json.string(input)),
    ])
  Nil
}

pub fn the_person_of_the_lead_pays_for_the_executors_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let lead = split.lead_of_bo(world)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  let account = "person/" <> world.bo.id
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(world.database),
      account:,
      period: context.period,
      limit_micro: Some(maximum_micro),
    )
  let assert #(200, _) = ask_model(world.context, a)
  assert ask_model(world.context, b)
    == #(409, "{\"error\":\"person_limit_reached\"}")
}

/// The turn of a program with the key of the team, split in two.
fn split_by_a_key(world: World) -> #(api_keys.Created, Turn, Turn) {
  let key = key_support.team_key(world.context, world.admin, world.team)
  let path = "teams/" <> world.team <> "/sessions/orders"
  let lead = key_support.asked_in(world.context, key, path)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead, parts)
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  #(key, a, b)
}

pub fn the_key_of_the_lead_pays_for_the_executors_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let #(key, a, b) = split_by_a_key(world)
  key_support.limit(world.context, key, maximum_micro)
  let assert #(200, _) = ask_model(world.context, a)
  assert ask_model(world.context, b)
    == #(409, "{\"error\":\"key_limit_reached\"}")
}

pub fn a_revoked_key_of_the_lead_stops_the_executors_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let #(key, a, _) = split_by_a_key(world)
  key_support.revoke(world.context, key)
  // Before any pass of the splits.
  assert ask_model(world.context, a).0 == 409
}

pub fn a_deadline_stops_the_executors_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let lead = split.lead(world)
  let assert [first, second] as parts = split.two()
  split_task_test.stored_only(world, lead, parts, 4)
  split.splits(world.context, lead.turn, parts)
  let #(a, a_claim) = split.take(world.context, first.title)
  assert admit(world.context, a, a_claim) == 204
  process.sleep(4100)
  // Before any pass: no claim, no paid request and no new command.
  assert admit(world.context, a, a_claim) == 409
  assert ask_model(world.context, a) == #(409, "{\"error\":\"turn_stopped\"}")
  // The lead is the oldest turn, then the second executor, which is given up.
  let #(again, _) = split.take(world.context, lead.title)
  assert !split.claimable(world.context, second.title)
  split_parts.pass(world.context)
  let results = split.split(world.context, again, parts)
  assert string.contains(send_support.content(results), "not finished in time")
  assert split.split(world.context, again, parts) == results
}

/// Nothing but the pass stops an executor that asks for nothing.
pub fn the_pass_stops_the_executors_of_an_expired_split_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let assert [first, _] as parts = split.two()
  split_task_test.stored_only(world, lead, parts, 4)
  split.splits(world.context, lead.turn, parts)
  let #(_, _) = split.take(world.context, first.title)
  process.sleep(4100)
  split_parts.pass(world.context)
  assert_stopped(world, lead)
}

pub fn a_stop_of_the_lead_stops_the_executors_test() -> Nil {
  use world <- board.with_world
  let world = with_provider(world, 12)
  let lead = split.lead(world)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(a, _) = split.take(world.context, first.title)
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> shared.conversation_name(1, lead.task)
    <> "/turns/"
    <> lead.turn.id
    <> "/stop"
  let assert #(200, _) = board.post(world, path, support.fresh("k"), [])
  // The claimed one is refused before the pass, too.
  assert ask_model(world.context, a) == #(409, "{\"error\":\"turn_stopped\"}")
  assert !split.claimable(world.context, second.title)
  split_parts.pass(world.context)
  assert_stopped(world, lead)
}

fn assert_stopped(world: World, lead: Lead) -> Nil {
  let stopped = fn(position) {
    case split.part_states(world, lead, position) {
      [state] -> state != "Running" && state != "Waiting"
      _ -> False
    }
  }
  assert stopped(0)
  assert stopped(1)
}

pub fn a_person_who_left_the_team_gets_no_results_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead_of_bo(world)
  let assert [first, second] as parts = split.two()
  assert split.split(world.context, lead.turn, parts) == send_support.waiting
  let #(a, _) = split.take(world.context, first.title)
  split.finish(world.context, a, "Secret answer")
  board.leave(world, world.bo.id)
  let reply = send_support.content(split.split(world.context, lead.turn, parts))
  assert !string.contains(reply, "Secret answer")
  assert string.contains(reply, "right")
  split_parts.pass(world.context)
  assert !split.claimable(world.context, second.title)
}
