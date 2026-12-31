//// The agent searches as the person of the turn, inside its team or outside
//// all teams. A member's conversations are not the conversations of the team.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/agent_support
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/key_support
import hub/send_support
import hub/support.{type Turn}
import hub/team_board_support.{type World} as board
import hub/trigger_loop
import hub/wake_loop
import people
import sessions
import trigger_wakes
import triggers

const denied = #(403, "{\"error\":\"tool_denied\"}")

const query = "{\"query\":\"decision\"}"

fn search(context: Context, turn: Turn, arguments: String) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(support.fresh("call"))),
    #("tool", json.string("session_search")),
    #("arguments", json.string(arguments)),
  ])
}

fn names(context: Context, turn: Turn, query: String) -> List(String) {
  let args = json.to_string(json.object([#("query", json.string(query))]))
  let content = search(context, turn, args) |> send_support.content
  let name = decode.at(["name"], decode.string)
  let assert Ok(found) =
    json.parse(content, decode.at(["matches"], decode.list(name)))
  found
}

fn in_team(
  world: World,
  person: String,
  team: String,
  answer: String,
) -> String {
  let context = world.context
  let name = support.fresh("conversation")
  let assert Ok(session) =
    context.conversations.open_team(
      person,
      team,
      name,
      support.fresh("session"),
    )
  let question = support.fresh("question")
  let assert Ok(_) =
    context.accept_message(
      session,
      support.fresh("r"),
      question,
      sessions.per_turn_sandbox,
    )
  let #(turn, _) = turns.take(context, question)
  turns.finish(context, turn, answer)
  name
}

pub fn a_team_agent_only_finds_its_person_in_this_team_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let me = people.local_user.id
  let query = support.fresh("decision")
  let team = in_team(world, me, world.team, query)
  let _ = in_team(world, world.bo.id, world.team, query)
  let other = company_people.team_of(world.database, world.admin, me)
  let _ = in_team(world, me, other, query)
  let own = support.fresh("personal")
  turns.finish(context, support.claimed(context, own), query)

  let question = support.fresh("question")
  board.say(world, support.fresh("current"), question)
  let #(turn, claim) = turns.take(context, question)
  assert list.contains(turns.tools(claim), "session_search")
  assert names(context, turn, query) == [team]
  turns.finish(context, turn, "done")
  let personal = support.claimed(context, support.fresh("current"))
  assert names(context, personal, query) == [own]
  turns.finish(context, personal, "done")
}

pub fn model_search_hides_named_chats_but_the_person_can_find_them_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("notes")
  agent_support.publish(
    database,
    "personal/local",
    name,
    1,
    "tools: [recall]\n",
    "Keep these notes separate.",
  )
  let secret = support.fresh("decision")
  let hidden = support.fresh("named-chat")
  let #(named, claim) =
    agent_support.asked(context, hidden, "person/local/" <> name)
  assert list.contains(turns.tools(claim), "recall")
  assert !list.contains(turns.tools(claim), "remember")
  assert search(context, named, query) == denied
  turns.finish(context, named, secret)
  let open = support.fresh("default-chat")
  turns.finish(context, support.claimed(context, open), secret)
  let viewer = support.claimed(context, support.fresh("reader"))
  assert names(context, viewer, secret) == [open]
  turns.finish(context, viewer, "done")

  let assert #(200, visible) =
    support.send(
      context,
      support.post(
        "/api/v1/session-search",
        support.access_token,
        support.fresh("search"),
        [#("query", json.string(secret))],
      ),
    )
  assert string.contains(visible, hidden)
  assert string.contains(visible, open)
}

// Public keys can even have the exact shape of a board, scheduled or wake run.
const public_keys = [
  "task-123",
  "trigger-123",
  "wake-123",
  "task-1-0123456789abcdef0123456789abcdef",
  "trigger-0123456789abcdef0123456789abcdef-123",
  "wake-0123456789abcdef0123456789abcdef",
]

fn ask(
  context: Context,
  name: String,
  key: String,
  text: String,
) -> #(Int, String) {
  let path = "/api/v1/sessions/" <> name <> "/messages"
  support.send(
    context,
    support.post(path, support.access_token, key, [
      #("text", json.string(text)),
    ]),
  )
}

pub fn public_keys_never_take_search_from_the_claim_or_call_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  use key <- list.each(public_keys)
  let name = support.fresh("chat")
  let prompt = support.fresh("question")
  assert ask(context, name, key, prompt)
    == #(202, "{\"sequence\":1,\"replayed\":false}")
  assert ask(context, name, key, prompt)
    == #(202, "{\"sequence\":1,\"replayed\":true}")
  let assert #(409, _) = ask(context, name, key, "Different")
  let #(turn, claim) = turns.take(context, prompt)
  assert list.contains(turns.tools(claim), "session_search")
  let assert #(200, _) = search(context, turn, query)
  turns.finish(context, turn, "done")
}

pub fn public_keys_never_hide_finished_turns_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let prompt = support.fresh("decision")
  let expected =
    list.map(public_keys, fn(key) {
      let name = support.fresh("chat")
      let assert #(202, _) = ask(context, name, key, prompt)
      let #(turn, _) = turns.take(context, prompt)
      turns.finish(context, turn, "done")
      name
    })
  let viewer = support.claimed(context, support.fresh("reader"))
  assert names(context, viewer, prompt) == list.reverse(expected)
  turns.finish(context, viewer, "done")
}

pub fn a_trigger_cannot_search_even_when_it_joins_a_claimed_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("current")
  let turn = support.claimed(context, name)
  let assert #(200, _) = search(context, turn, query)
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let prompt = support.fresh("automatic")
  let draft =
    triggers.draft(
      None,
      "Report",
      prompt,
      Some(name),
      triggers.once(now - 5),
      None,
      triggers.kept,
    )
  let assert Ok(_) =
    triggers.create(
      database,
      person_id: people.local_user.id,
      draft:,
      now: now - 9,
    )
  trigger_loop.pass(context, now:)
  assert search(context, turn, query) == denied
  // Failing the turn sends its unread correction to the next one.
  let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, "ended")
  let #(run, claim) = turns.take(context, prompt)
  assert !list.contains(turns.tools(claim), "session_search")
  assert search(context, run, query) == denied
  turns.finish(context, run, "done")
  let viewer = support.claimed(context, support.fresh("reader"))
  assert names(context, viewer, prompt) == []
  turns.finish(context, viewer, "done")
}

pub fn a_background_wake_cannot_search_as_the_person_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("conversation")
  turns.finish(context, support.claimed(context, name), "started")
  let prompt = support.fresh("process")
  let assert Ok(Nil) =
    trigger_wakes.add(
      database,
      support.fresh("id"),
      "local",
      name,
      "local",
      7,
      "",
    )
  wake_loop.pass(context, fn(_, _, _) { Ok(#(False, "ended", prompt)) })
  let #(turn, claim) = turns.take(context, prompt)
  assert !list.contains(turns.tools(claim), "session_search")
  assert search(context, turn, query) == denied
  turns.finish(context, turn, "done")
  let viewer = support.claimed(context, support.fresh("reader"))
  assert names(context, viewer, prompt) == []
  turns.finish(context, viewer, "done")
}

pub fn a_program_does_not_search_as_the_person_who_made_the_key_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let key = key_support.key(context, people.local_user.id)
  let prompt = support.fresh("orders")
  let assert #(202, _) = key_support.say(context, key, "orders", prompt)
  let #(turn, claim) = turns.take(context, prompt)
  assert !list.contains(turns.tools(claim), "session_search")
  assert search(context, turn, query) == denied
  turns.finish(context, turn, "done")
}

pub fn the_board_and_its_executors_get_no_search_test() -> Nil {
  use world <- board.with_world
  let lead = turns.lead(world)
  assert !list.contains(turns.tools(lead.claim), "session_search")
  assert search(world.context, lead.turn, query) == denied
  let parts = turns.two()
  assert turns.split(world.context, lead.turn, parts) == send_support.waiting
  list.each(parts, fn(part) {
    let #(turn, claim) = turns.take(world.context, part.title)
    assert !list.contains(turns.tools(claim), "session_search")
    assert search(world.context, turn, query) == denied
    turns.finish(world.context, turn, "done")
  })
  let _ = send_support.content(turns.split(world.context, lead.turn, parts))
  turns.finish(world.context, lead.turn, "done")
}

pub fn a_claim_does_not_let_the_agent_choose_a_person_or_team_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let question = support.fresh("question")
  board.say(world, support.fresh("current"), question)
  let #(turn, _) = turns.take(context, question)
  list.each([#("person", world.bo.id), #("team", world.team)], fn(field) {
    let args =
      json.to_string(
        json.object([
          #("query", json.string("decision")),
          #(field.0, json.string(field.1)),
        ]),
      )
    assert search(context, turn, args)
      == #(422, "{\"error\":\"invalid_query\"}")
  })
  board.leave(world, people.local_user.id)
  assert search(context, turn, query) == #(409, "{\"error\":\"turn_stopped\"}")
}
