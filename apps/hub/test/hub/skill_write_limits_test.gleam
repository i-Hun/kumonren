//// The write boundaries of the skills tool.

import audit
import gleam/http.{Get}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support
import hub/agent_support
import hub/api_session_support as browser
import hub/autonomy
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/key_support
import hub/skill_support
import hub/skill_turn_api
import hub/stuck_support as owner
import hub/support.{type Turn}
import hub/team_board_support.{type World} as board
import people
import person_autonomy
import wisp.{type Request}

const scope = skill_support.mine

fn skill_request(turn: Turn, fields: List(#(String, String))) -> Request {
  let body = list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  support.post(
    "/internal/v1/turns/" <> turn.id <> "/skills",
    turn.token,
    support.fresh("k"),
    body,
  )
}

fn ask(
  context: Context,
  turn: Turn,
  fields: List(#(String, String)),
) -> #(Int, String) {
  support.send(context, skill_request(turn, fields))
}

fn create(name: String) -> List(#(String, String)) {
  [
    #("action", "create"),
    #("name", name),
    #("description", "Reconciles invoices."),
    #("instructions", "Count."),
  ]
}

fn patch(name: String, old: String, new: String) -> List(#(String, String)) {
  [
    #("action", "patch"),
    #("name", name),
    #("old_text", old),
    #("new_text", new),
  ]
}

fn undo(name: String) -> List(#(String, String)) {
  [#("action", "undo"), #("name", name)]
}

fn suggest(context: Context, turn: Turn) -> Int {
  ask(context, turn, [
    #("action", "suggest"),
    #("name", support.fresh("s")),
    #("description", "Reconciles invoices."),
    #("instructions", "Count."),
  ]).0
}

/// A turn of the agent that everybody has.
fn base_turn(context: Context) -> Turn {
  support.claimed(context, support.fresh("s"))
}

/// A skill of the local user with two versions, so there is one to undo to.
fn saved_skill(context: Context) -> String {
  let name = support.fresh("s")
  skill_support.published_by_others(context.database, scope, name)
  let turn = base_turn(context)
  let assert #(200, _) = ask(context, turn, patch(name, "others", "second"))
  name
}

/// What is in use, as the base agent reads it.
fn text(context: Context, name: String) -> String {
  let assert #(200, body) =
    ask(context, base_turn(context), [
      #("action", "read"),
      #("scope", scope),
      #("name", name),
    ])
  body
}

/// A published agent with these lines about tools and skills.
fn agent(context: Context, lines: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(context.database, "company", name, 1, lines, "Help.")
  "company/" <> name
}

fn written_turn(context: Context, agent: String) -> Turn {
  let #(turn, _) = agent_support.asked(context, support.fresh("s"), agent)
  turn
}

fn executor_of(context: Context, lead: Turn) -> #(Turn, String) {
  let part = split.part(support.fresh("Part"), "")
  split.splits(context, lead, [part])
  split.take(context, part.title)
}

fn refused_with_advice(answer: #(Int, String)) -> Nil {
  assert answer.0 == 422
  assert string.contains(answer.1, "suggest")
}

/// The turn may patch and undo `named` and nothing else.
fn writes_only(
  context: Context,
  turn: Turn,
  named: String,
  other: String,
) -> Nil {
  let before = text(context, other)
  let new = support.fresh("s")
  refused_with_advice(ask(context, turn, create(new)))
  refused_with_advice(ask(context, turn, patch(other, "second", "third")))
  refused_with_advice(ask(context, turn, undo(other)))
  assert text(context, other) == before
  assert ask(context, base_turn(context), undo(new)).1
    |> string.contains("no such skill")
  assert suggest(context, turn) == 200

  let assert #(200, _) = ask(context, turn, patch(named, "second", "third"))
  assert string.contains(text(context, named), "third")
  let assert #(200, _) = ask(context, turn, undo(named))
  assert string.contains(text(context, named), "second")
}

pub fn a_written_agent_writes_only_a_skill_that_it_names_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let named = saved_skill(context)
  let other = saved_skill(context)
  let lines = "skills: [" <> scope <> "/" <> named <> "]\n"
  let turn = written_turn(context, agent(context, lines))
  writes_only(context, turn, named, other)
}

pub fn a_written_agent_that_names_no_skill_writes_none_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = saved_skill(context)
  let turn = written_turn(context, agent(context, ""))
  let before = text(context, name)
  refused_with_advice(ask(context, turn, create(support.fresh("s"))))
  refused_with_advice(ask(context, turn, patch(name, "second", "third")))
  refused_with_advice(ask(context, turn, undo(name)))
  assert text(context, name) == before
}

pub fn an_executor_cannot_change_even_a_skill_its_agent_names_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let named = saved_skill(context)
  let lines =
    "tools: [sandbox, split_task]\nskills: [" <> scope <> "/" <> named <> "]\n"
  let lead = written_turn(context, agent(context, lines))
  let #(turn, claim) = executor_of(context, lead)
  let tools = split.tools(claim)
  assert list.filter(tools, fn(tool) { tool == "skills_read_only" })
    == ["skills_read_only"]
  assert list.unique(tools) == tools
  let before = text(context, named)
  let #(patched, _) = ask(context, turn, patch(named, "second", "third"))
  let after_patch = text(context, named)
  let #(undone, _) = ask(context, turn, undo(named))
  let after_undo = text(context, named)
  assert #(after_patch, after_undo) == #(before, before)
  assert #(patched, undone) == #(403, 403)
  assert suggest(context, turn) == 200
}

pub fn the_skill_handler_refuses_every_write_of_an_executor_test() -> Nil {
  use person <- owner.with_owner
  let context = Context(..person.context, autonomy: autonomy.Full)
  owner.allow(person, person_autonomy.Skill)
  let #(_, lead) = owner.chat(person)
  let name = support.fresh("s")
  let new = support.fresh("s")
  let personal = "personal/" <> person.id
  skill_support.published_by_others(context.database, personal, name)
  let assert #(200, _) = ask(context, lead, patch(name, "others", "second"))

  let read = fn(skill) {
    skill_support.call(Get, "/" <> skill, personal)
    |> browser.with_cookie(person.browser.cookie)
    |> support.send(context, _)
  }
  let assert #(200, _) as before = read(name)
  let #(turn, claim) = executor_of(context, lead)
  let tools = split.tools(claim)
  assert list.filter(tools, fn(tool) { tool == "skills_read_only" })
    == ["skills_read_only"]
  assert list.unique(tools) == tools
  let direct = fn(fields) {
    skill_turn_api.call(skill_request(turn, fields), context, turn.id).status
  }
  let created = direct(create(new))
  let #(new_status, _) = read(new)
  let patched = direct(patch(name, "second", "third"))
  let after_patch = read(name)
  let undone = direct(undo(name))
  let after_undo = read(name)
  assert #(new_status, after_patch, after_undo) == #(404, before, before)
  assert #(created, patched, undone) == #(403, 403, 403)
}

/// Each write is refused as what is the person's own, and is in the action log.
fn writes_nothing_for_a_key(world: World, turn: Turn, name: String) -> Nil {
  let context = world.context
  let new = support.fresh("s")
  use write <- list.each([
    create(new),
    patch(name, "second", "third"),
    undo(name),
  ])
  let mark = action_log_support.mark(world.database)
  assert ask(context, turn, write) == key_support.problem("tool_denied", 403)
  let entries =
    action_log_support.after(world.database, mark)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("tool.refused")
  let assert [#(_, audit.Engine, _, audit.Denied)] =
    action_log_support.who(entries)
  Nil
}

pub fn a_program_with_a_key_writes_no_skill_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let name = saved_skill(context)
  let before = text(context, name)
  let key = key_support.key(context, people.local_user.id)
  let turn = key_support.asked(context, key, support.fresh("orders"))
  writes_nothing_for_a_key(world, turn, name)
  assert suggest(context, turn) == 200
  assert text(context, name) == before
  key_support.revoke(context, key)
}

/// A key of a person splits nothing, so the lead is paid by a key of the team.
pub fn an_executor_of_a_lead_paid_by_a_key_writes_no_skill_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let name = saved_skill(context)
  let before = text(context, name)
  let key = key_support.team_key(context, world.admin, world.team)
  let path = "teams/" <> world.team <> "/sessions/" <> support.fresh("s")
  let lead = key_support.asked_in(context, key, path)
  let #(turn, _) = executor_of(context, lead)
  writes_nothing_for_a_key(world, turn, name)
  assert suggest(context, turn) == 200
  assert text(context, name) == before
  key_support.revoke(context, key)
}
