//// What the action log keeps of the decisions about team agents. Tests share
//// one database, so entries are read by their actor or their target.

import audit
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/access
import hub/action_log_support
import hub/company_people
import hub/context.{type Context}
import hub/record
import hub/sandbox_reaper
import hub/sandbox_reaper_test
import hub/support
import people
import pog
import rights
import sessions
import wisp

fn hub(database: pog.Connection) -> Context {
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  context
}

/// A team with one member who is not the local user.
fn with_member(
  run: fn(pog.Connection, Context, people.Person, String, String) -> Nil,
) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let person = company_people.someone(database, "Ann")
  let team = company_people.team_of(database, admin, person.id)
  run(database, hub(database), person, team, admin)
}

/// The member asks the agent of the team; the turn is claimed.
fn asked(
  database: pog.Connection,
  context: Context,
  person: people.Person,
  team: String,
) -> #(String, support.Turn) {
  let name = support.fresh("plan")
  let question = support.fresh("question")
  let response =
    access.open_team_conversation(context, person, team, name, fn(id) {
      let assert Ok(_) =
        context.accept_message(id, "r", question, sessions.per_turn_sandbox)
      wisp.ok()
    })
  assert response.status == 200
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  let assert Ok(session) =
    rights.find_team_session(
      rights.postgres(database),
      person: person.id,
      team:,
      name:,
    )
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  #(session, turn)
}

pub fn somebody_outside_the_team_is_recorded_as_refused_test() -> Nil {
  use database, context, _, _, admin <- with_member
  let stranger = company_people.someone(database, "Bo")
  let team =
    company_people.team_of(
      database,
      admin,
      company_people.someone(database, "Cy").id,
    )
  let from = action_log_support.mark(database)
  let response =
    access.require_member(context, stranger, team, fn() { wisp.ok() })
  assert response.status == 404
  let actor = audit.Person(stranger.id)
  let found =
    action_log_support.named(
      action_log_support.after(database, from),
      "conversation.access",
    )
    |> list.filter(fn(entry) { entry.action.actor == actor })
  assert action_log_support.who(found)
    == [#("conversation.access", actor, None, audit.Denied)]
  assert action_log_support.targeting(found, "conversation") == found
}

pub fn no_engine_work_for_somebody_who_left_the_team_is_recorded_test() -> Nil {
  use database, context, person, team, admin <- with_member
  let #(session, _) = asked(database, context, person, team)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: person.id,
      role: None,
      seen: 1,
      person: admin,
    )
  let from = action_log_support.mark(database)
  assert access.may_work(context, session) == Error(access.NotActive)
  let found =
    action_log_support.after(database, from)
    |> action_log_support.targeting(record.session_target(person.id, session))
  assert action_log_support.who(found)
    == [#("engine.work", audit.Engine, Some(person.id), audit.Denied)]
}

pub fn the_board_refused_to_a_team_turn_is_recorded_test() -> Nil {
  use database, context, person, team, _ <- with_member
  let #(_, turn) = asked(database, context, person, team)
  assert support.call(context, turn, turn.token, "tasks", "k", [
      #("action", json.string("list")),
      #("title", json.string("x")),
    ])
    == #(403, "{\"error\":\"tool_denied\"}")
  let found =
    action_log_support.after(database, 0)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("tool.refused")
  assert action_log_support.who(found)
    == [#("tool.refused", audit.Engine, Some(person.id), audit.Denied)]
}

pub fn the_removal_of_a_sandbox_is_recorded_once_test() -> Nil {
  use database, context, person, team, _ <- with_member
  let #(_, turn) = asked(database, context, person, team)
  let removals = fn() {
    action_log_support.after(database, 0)
    |> action_log_support.targeting("turn/" <> turn.id)
    |> action_log_support.named("sandbox.remove")
  }
  let assert Ok(_) =
    sessions.complete_turn(context.turns, turn.id, 1, "done", "")
  let assert Ok(Nil) =
    sandbox_reaper.pass(
      database,
      sandbox_reaper_test.removal(fn(_) {
        Error(sandbox_reaper.OtherStatus(503))
      }),
    )
  assert removals() == []
  let launcher = sandbox_reaper_test.removal(fn(_) { Ok(Nil) })
  let assert Ok(Nil) = sandbox_reaper.pass(database, launcher)
  let assert Ok(Nil) = sandbox_reaper.pass(database, launcher)
  assert action_log_support.who(removals())
    == [
      #("sandbox.remove", audit.Installation, Some(person.id), audit.Done),
    ]
}
