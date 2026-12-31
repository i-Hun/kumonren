//// What a role from before the company sign-in opens to the token and to a
//// key, read by what the request does, and what the right roles still open.

import api_keys
import gleam/dynamic/decode
import gleam/http.{Get}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/emergency_support
import hub/key_support
import hub/router
import hub/support
import people
import pog
import rights
import wisp/simulate

pub fn a_left_over_auditor_reads_nothing_with_the_token_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  auditor(context, admin)
  let request =
    simulate.request(Get, "/api/v1/people")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  assert router.handle(request, context).status == 403
  assert review(context)
    == rights.Review(
      company: False,
      operates: False,
      administers: False,
      teams: [],
    )
  // The roles of the people of the company stay.
  assert rights.require_administrator(
      rights.postgres(context.database),
      person: admin,
    )
    == Ok(Nil)
}

pub fn a_left_over_auditor_goes_before_a_program_key_counts_test() -> Nil {
  use context, _, admin <- emergency_support.with_company
  emergency_support.switch(context, False)
  let key = key_support.key(context, people.local_user.id)
  auditor(context, admin)
  let path = "notifications"
  let _ = key_support.read(context, key, "keys/" <> key.id <> "/" <> path)
  assert review(context)
    == rights.Review(
      company: False,
      operates: False,
      administers: False,
      teams: [],
    )
}

/// The key asks the agent of a team, where the local user has a role from
/// before: nothing is started. Under `emergency on` the same request is taken.
pub fn a_left_over_team_role_starts_nothing_test() -> Nil {
  use plain, _, admin <- emergency_support.with_company
  let context = support.with_sandboxes(plain)
  emergency_support.switch(context, False)
  let team = team(context, admin)
  lead(context, admin, team)
  let key = team_agent_key(context, team)
  let before = messages(context)
  let #(by_key, _) = say(context, key.secret, team, "k-1")
  assert by_key == 404
  lead(context, admin, team)
  let #(by_token, _) = say(context, support.access_token, team, "t-1")
  assert by_token == 404
  assert messages(context) == before

  emergency_support.switch(context, True)
  lead(context, admin, team)
  assert say(context, key.secret, team, "k-2").0 == 202
  assert say(context, support.access_token, team, "t-2").0 == 202
  assert messages(context) == before + 2
}

/// Without a company sign-in the local user is a person like any other.
pub fn without_a_company_the_team_role_of_the_local_user_counts_test() -> Nil {
  use plain, _, admin <- emergency_support.with_company
  let context = support.with_sandboxes(plain)
  emergency_support.switch(context, False)
  let team = team(context, admin)
  lead(context, admin, team)
  let key = team_agent_key(context, team)
  let personal = Context(..context, company: None)
  assert say(personal, key.secret, team, "k-1").0 == 202
  assert say(personal, support.access_token, team, "t-1").0 == 202
}

/// A role that cannot be taken away lets nothing start, and the failure is
/// the hub's, not a refusal of the caller.
pub fn nothing_starts_while_the_old_role_cannot_be_taken_test() -> Nil {
  use plain, _, admin <- emergency_support.with_company
  let context = support.with_sandboxes(plain)
  emergency_support.switch(context, False)
  let team = team(context, admin)
  lead(context, admin, team)
  let key = team_agent_key(context, team)
  run(
    context.database,
    "create or replace function refuse_withdrawal() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run(
    context.database,
    "create trigger refuse_withdrawal before insert on rights.role_change
     for each row when (new.person = 'local' and new.role is null)
     execute function refuse_withdrawal()",
  )
  let before = messages(context)
  let by_key = say(context, key.secret, team, "k-1").0
  let by_token = say(context, support.access_token, team, "t-1").0
  run(context.database, "drop trigger refuse_withdrawal on rights.role_change")
  run(context.database, "drop function refuse_withdrawal()")
  assert by_key == 500
  assert by_token == 500
  assert messages(context) == before
}

fn auditor(context: Context, admin: String) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(context.database),
      scope: "company",
      member: people.local_user.id,
      role: Some(rights.Auditor),
      seen: seen(context, "company", admin),
      person: admin,
    )
  Nil
}

fn team(context: Context, admin: String) -> String {
  let name = string.lowercase(support.fresh("t"))
  let assert Ok(_) =
    rights.create_team(
      rights.postgres(context.database),
      team: name,
      person: admin,
    )
  name
}

fn lead(context: Context, admin: String, team: String) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(context.database),
      scope: "team/" <> team,
      member: people.local_user.id,
      role: Some(rights.Lead),
      seen: seen(context, "team/" <> team, admin),
      person: admin,
    )
  Nil
}

/// The last change of the local user's role in the scope.
fn seen(context: Context, scope: String, admin: String) -> Int {
  let assert Ok(changes) =
    rights.list_roles(rights.postgres(context.database), scope:, person: admin)
  case
    list.filter(changes, fn(change) { change.member == people.local_user.id })
    |> list.last
  {
    Ok(change) -> change.number
    Error(Nil) -> 0
  }
}

fn review(context: Context) -> rights.Review {
  let assert Ok(review) =
    rights.review(
      rights.postgres(context.database),
      person: people.local_user.id,
    )
  review
}

fn team_agent_key(context: Context, team: String) -> api_keys.Created {
  key_support.key_for(
    context,
    people.local_user.id,
    team: Some(team),
    agent: None,
    seconds: 3600,
  )
}

fn say(
  context: Context,
  token: String,
  team: String,
  text: String,
) -> #(Int, String) {
  let path = "/api/v1/teams/" <> team <> "/sessions/orders/messages"
  support.send(
    context,
    support.post(path, token, support.fresh(text), [
      #("text", json.string(text)),
    ]),
  )
}

/// How many messages wait in every conversation: tests take the difference.
fn messages(context: Context) -> Int {
  let assert Ok(pog.Returned(rows: [count], ..)) =
    pog.query("select count(*)::int from sessions.message")
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(context.database)
  count
}

fn run(database: pog.Connection, statement: String) -> Nil {
  let assert Ok(_) = pog.query(statement) |> pog.execute(database)
  Nil
}
