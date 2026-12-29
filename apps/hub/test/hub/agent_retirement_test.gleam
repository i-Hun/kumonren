//// A retired agent takes no new turn, one that has a version finishes it, and
//// retirement undoes neither a quarantine nor a share that was taken back

import agent_fence
import gleam/erlang/process
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_quarantine
import hub/agent_support
import hub/context.{type Context, Context}
import hub/delegation_support
import hub/openapi_calls
import hub/send_support
import hub/skill_support
import hub/support
import hub/team_board_support as board
import hub/written_agent
import models
import people
import pog
import sessions
import skill_hub

const mine = "personal/local"

fn retire(
  context: Context,
  name: String,
  retired: Bool,
  revision: Int,
) -> #(Int, String) {
  support.send(
    context,
    skill_support.call(Put, "/" <> name <> "/retired", mine)
      |> skill_support.with_json([
        #("retired", json.bool(retired)),
        #("revision", json.int(revision)),
      ]),
  )
}

fn use_version(
  context: Context,
  name: String,
  version: Int,
  moves: Int,
) -> #(Int, String) {
  support.send(
    context,
    skill_support.call(Put, "/" <> name <> "/in-use", mine)
      |> skill_support.with_json([
        #("version", json.int(version)),
        #("moves", json.int(moves)),
      ]),
  )
}

fn read(context: Context, path: String) -> String {
  let assert #(200, body) =
    support.send(context, skill_support.call(Get, path, mine))
  body
}

fn published(database: pog.Connection) -> String {
  let name = support.fresh("a")
  agent_support.publish(database, mine, name, 1, "", "First.")
  name
}

/// Claims until the turn of this conversation has ended, one claim a turn.
fn claim_until_over(
  context: Context,
  session: String,
  left: Int,
) -> List(sessions.State) {
  let states = support.states(context, session)
  case list.last(states) == Ok(sessions.Running) && left > 0 {
    True -> {
      let _ = support.claim(context, support.fresh("claim"))
      claim_until_over(context, session, left - 1)
    }
    False -> states
  }
}

pub fn a_retired_agent_takes_no_new_turn_and_a_claimed_one_finishes_test() -> Nil {
  use database <- support.with_database
  use other <- support.with_database
  let context = support.hub(database, None)
  let name = published(database)
  let agent = mine <> "/" <> name
  let session = support.fresh("s")
  let #(turn, _) = agent_support.asked(context, session, agent)
  let queued = support.fresh("q")
  let assert #(202, _) = agent_support.say(context, queued, queued, agent)

  assert retire(context, name, True, 0) == #(200, "{\"replayed\":false}")
  assert retire(context, name, True, 0) == #(200, "{\"replayed\":true}")

  // The claimed turn goes on after a restart of the hub, with its version.
  let restarted = support.hub(other, None)
  let assert #(200, again) = support.claim(restarted, turn.claim_key)
  assert string.contains(again, "First.")
  let assert #(200, _) =
    support.call(restarted, turn, turn.token, "renew", "renew", [])
  finish(restarted, turn)
  // The waiting one ends at its claim, and a new conversation cannot name it.
  assert claim_until_over(restarted, queued, 50)
    == [sessions.Failed("agent_not_available")]
  let assert #(404, _) =
    agent_support.say(restarted, support.fresh("s"), support.fresh("m"), agent)
  let listed = support.send(restarted, skill_support.call(Get, "", mine)).1
  assert string.contains(listed, name)
  assert string.contains(
    read(restarted, "/" <> name <> "/history"),
    "\"retired\":true",
  )

  assert retire(restarted, name, False, 1) == #(200, "{\"replayed\":false}")
  let #(fresh, claim) =
    agent_support.asked(restarted, support.fresh("s"), agent)
  assert string.contains(claim, "First.")
  finish(restarted, fresh)
}

fn finish(context: Context, turn: support.Turn) -> Nil {
  let answer = json.object([#("text", json.string("Done"))]) |> json.to_string
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "finish", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("draft")),
    ])
  Nil
}

pub fn history_says_who_released_and_retired_and_a_turn_which_version_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = published(database)
  agent_support.publish(database, mine, name, 2, "", "Second.")
  let session = support.fresh("s")
  let #(turn, _) = agent_support.asked(context, session, mine <> "/" <> name)
  finish(context, turn)
  assert use_version(context, name, 1, 2).0 == 200
  assert retire(context, name, True, 0).0 == 200
  assert retire(context, name, False, 1).0 == 200

  let history = read(context, "/" <> name <> "/history")
  assert string.contains(history, "\"author\":\"other\"")
  assert string.contains(
    history,
    "{\"move\":3,\"version\":1,\"moved_by\":\"local\"",
  )
  assert string.contains(history, "\"retired\":false")
  assert string.contains(history, "{\"revision\":2,\"retired\":false,")
  assert string.contains(history, "{\"revision\":1,\"retired\":true,")
  let assert #(200, shown) =
    support.send(context, openapi_calls.get("/api/v1/sessions/" <> session))
  assert string.contains(
    shown,
    "\"agent\":\"" <> mine <> "/" <> name <> ":2\",\"models\"",
  )
}

pub fn only_one_of_two_decisions_on_the_same_history_holds_test() -> Nil {
  use database <- support.with_database
  use other <- support.with_database
  let context = support.hub(database, None)
  let name = published(database)
  agent_support.publish(database, mine, name, 2, "", "Second.")
  agent_support.publish(database, mine, name, 3, "", "Third.")
  let rival = support.hub(other, None)

  // Two releases that saw the same three moves.
  let releases =
    both(fn() { use_version(context, name, 1, 3).0 }, fn() {
      use_version(rival, name, 2, 3).0
    })
  assert releases == [200, 409]

  // Two people retire and nothing else was decided: the second request is the
  // same person's here, so it replays.
  let retirements =
    both(fn() { retire(context, name, True, 0).1 }, fn() {
      retire(rival, name, True, 0).1
    })
  assert list.sort(retirements, string.compare)
    == ["{\"replayed\":false}", "{\"replayed\":true}"]
  // A stale page cannot bring it back.
  assert retire(context, name, False, 0)
    == #(409, "{\"error\":\"retirement_changed\"}")
}

fn both(first: fn() -> a, second: fn() -> a) -> List(a) {
  let done = process.new_subject()
  process.spawn(fn() { process.send(done, first()) })
  process.spawn(fn() { process.send(done, second()) })
  let assert Ok(one) = process.receive(done, 10_000)
  let assert Ok(two) = process.receive(done, 10_000)
  [one, two]
  |> list.sort(fn(a, b) { string.compare(string.inspect(a), string.inspect(b)) })
}

pub fn a_quarantine_holds_whatever_retirement_and_the_version_say_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = published(database)
  agent_support.publish(database, mine, name, 2, "", "Second.")
  let agent = mine <> "/" <> name
  let assert Ok(_) =
    agent_quarantine.change(
      context,
      mine,
      name,
      people.local_user.id,
      "unsafe",
      0,
      True,
    )
  // Both stay possible while it is held, and neither lifts the hold.
  assert retire(context, name, True, 0).0 == 200
  assert retire(context, name, False, 1).0 == 200
  assert use_version(context, name, 1, 2).0 == 200
  assert agent_support.say(context, support.fresh("s"), "hello", agent)
    == #(409, "{\"error\":\"agent_quarantined\"}")
  assert written_agent.may_choose(context, people.local_user.id, None, agent)
    == Error(written_agent.NotThere)
}

pub fn a_rollback_brings_back_no_share_that_was_taken_back_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let scope = "personal/" <> support.fresh("p")
  let name = support.fresh("a")
  agent_support.publish(database, scope, name, 1, "", "First.")
  agent_support.publish(database, scope, name, 2, "", "Second.")
  let store = skill_hub.postgres(database)
  let share = fn(grant, seen) {
    let assert Ok(_) =
      skill_hub.change_access(
        store,
        scopes: [scope],
        scope:,
        name:,
        with: mine,
        grant:,
        seen:,
        person: "other",
      )
    Nil
  }
  share(skill_hub.given, 0)
  share(skill_hub.not_given, 1)
  agent_support.put_in_use(database, scope, name, 1, 2)
  assert written_agent.may_choose(
      context,
      people.local_user.id,
      None,
      scope <> "/" <> name,
    )
    == Error(written_agent.NotThere)
}

/// A consultation and a split start work too.
pub fn a_retired_agent_is_neither_asked_nor_given_a_part_test() -> Nil {
  use world <- board.with_world
  let name = support.fresh("helper")
  let scope = "team/" <> world.team
  agent_support.publish(
    world.database,
    scope,
    name,
    1,
    "tools: [send]\n",
    "Check arithmetic.",
  )
  let agent = scope <> "/" <> name
  let sent = process.new_subject()
  let provider = support.provider(sent, support.model, fn() { Nil })
  let context = Context(..world.context, provider: Some(provider))
  let turn = support.claimed(context, support.fresh("ask"))
  let assert Ok(_) =
    agent_fence.record_retirement(
      world.database,
      scope,
      name,
      1,
      retired: True,
      actor: world.admin,
    )
  let arguments =
    json.object([
      #("agent", json.string(agent)),
      #("question", json.string("Two plus two?")),
    ])
    |> json.to_string
  let answer =
    support.call(context, turn, turn.token, "send", support.fresh("send"), [
      #("call_id", json.string("call-1")),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(arguments)),
    ])
  assert string.contains(answer.1, "agent unavailable")
  assert support.count(sent) == 0
  delegation_support.finish(context, turn, "Done")

  let lead = delegation_support.lead(world)
  let parts = [delegation_support.part(support.fresh("Part"), agent)]
  let split = delegation_support.split(world.context, lead.turn, parts)
  assert string.contains(split.1, "that agent is retired")
}

pub fn retirement_alone_closes_new_choices_and_shows_on_the_card_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = published(database)
  let agent = mine <> "/" <> name
  let choose = fn() {
    written_agent.may_choose(context, people.local_user.id, None, agent)
  }
  let assert Ok(_) = choose()
  // Somebody else decided: the same decision of this person is not a replay.
  let assert Ok(_) =
    agent_fence.record_retirement(
      database,
      mine,
      name,
      1,
      retired: True,
      actor: "other",
    )
  assert retire(context, name, True, 0)
    == #(409, "{\"error\":\"retirement_changed\"}")
  assert choose() == Error(written_agent.NotThere)
  let assert #(200, cards) =
    support.send(context, openapi_calls.get("/api/v1/written-agents"))
  // The fields of a card stand before its name.
  let assert Ok(#(before, _)) =
    string.split_once(cards, "\"agent\":\"" <> agent <> "\"")
  let assert Ok(card) = list.last(string.split(before, "{"))
  assert string.contains(card, "\"may_invoke\":false")
  assert string.contains(card, "\"retired\":true")
}

/// The agent `team/name` of a world, and its retirement by the administrator.
fn helper(world: board.World) -> #(String, fn() -> Nil) {
  let name = support.fresh("helper")
  let scope = "team/" <> world.team
  agent_support.publish(
    world.database,
    scope,
    name,
    1,
    "tools: [send]\n",
    "Check arithmetic.",
  )
  let retire = fn() {
    let assert Ok(_) =
      agent_fence.record_retirement(
        world.database,
        scope,
        name,
        1,
        retired: True,
        actor: world.admin,
      )
    Nil
  }
  #(scope <> "/" <> name, retire)
}

pub fn a_finished_part_is_delivered_after_its_agent_is_retired_test() -> Nil {
  use world <- board.with_world
  let #(agent, retire) = helper(world)
  let lead = delegation_support.lead(world)
  let part = delegation_support.part(support.fresh("Part"), agent)
  let ask = fn() { delegation_support.split(world.context, lead.turn, [part]) }
  assert ask() == send_support.waiting
  let #(worker, _) = delegation_support.take(world.context, part.title)
  delegation_support.finish(world.context, worker, "Good result")
  retire()
  assert string.contains(send_support.content(ask()), "Good result")
}

pub fn a_consultation_asked_before_retirement_is_answered_test() -> Nil {
  use world <- board.with_world
  let #(agent, retire) = helper(world)
  let provider =
    models.provider(fn(_) {
      retire()
      Ok(models.Answer(
        model: support.model,
        output: "{\"content\":\"Four\",\"tool_calls\":[],\"cut\":false}",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let context = Context(..world.context, provider: Some(provider))
  let turn = support.claimed(context, support.fresh("ask"))
  let arguments =
    json.object([
      #("agent", json.string(agent)),
      #("question", json.string("Two plus two?")),
    ])
    |> json.to_string
  let answer =
    support.call(context, turn, turn.token, "send", support.fresh("send"), [
      #("call_id", json.string("call-1")),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(arguments)),
    ])
  assert string.contains(answer.1, "Four")
  delegation_support.finish(context, turn, "Done")
}
