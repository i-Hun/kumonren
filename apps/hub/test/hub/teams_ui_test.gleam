//// Team roles in the browser, through the router, with people of a company.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/http.{Get, Post}
import gleam/http/response
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/router
import hub/support
import people.{type Person}
import pog
import rights
import wisp
import wisp/simulate

type Signed {
  Signed(person: Person, cookie: String)
}

fn provider(name: String) -> people.Provider {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name:, refresh_token: None)
  people.custom_provider(
    issuer: "https://login.example",
    fresh_seconds: 300,
    grant_secret: "a secret of the tests",
    grant_url: fn(_, _) { Ok("https://login.example") },
    sign_in_url: fn(_) { Ok("https://login.example") },
    exchange: fn(_, _) { Ok(word) },
    refresh: fn(_, _) { Ok(word) },
  )
}

fn sign_in(db: pog.Connection, name: String) -> Signed {
  let attempt = people.new_attempt()
  let assert Ok(people.SignedIn(person:, cookie:)) =
    people.sign_in_company(
      people.postgres(db),
      provider(name),
      door: people.Everybody(first_administrator: None),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
    )
  Signed(person:, cookie:)
}

fn with_hub(run: fn(Context, pog.Connection) -> Nil) -> Nil {
  use db <- support.with_database
  let company = Some(provider("nobody"))
  run(Context(..support.hub(db, None), company:), db)
}

fn send(ctx: Context, who: Signed, request: wisp.Request) -> #(Int, String) {
  let response =
    request
    |> simulate.cookie("__Host-kumoren", who.cookie, wisp.PlainText)
    |> router.handle(ctx)
  #(response.status, simulate.read_body(response))
}

fn get(ctx: Context, who: Signed, path: String) -> #(Int, String) {
  send(ctx, who, simulate.request(Get, path))
}

fn post(
  ctx: Context,
  who: Signed,
  path: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let fields = [#("csrf", people.form_key(who.cookie)), ..fields]
  send(ctx, who, simulate.request(Post, path) |> simulate.form_body(fields))
}

fn give(
  ctx: Context,
  who: Signed,
  team: String,
  member: Person,
  seen: String,
  role: String,
) -> #(Int, String) {
  let fields = [#("member", seen <> ":" <> member.id), #("role", role)]
  post(ctx, who, "/teams/" <> team, fields)
}

fn may(
  db: pog.Connection,
  who: Signed,
  team: String,
  action: rights.Action,
) -> Result(Nil, rights.Refusal) {
  rights.check(
    rights.postgres(db),
    person: who.person.id,
    action:,
    scope: "team/" <> team,
  )
}

/// A team with a lead and a member, made by an administrator.
fn with_team(
  db: pog.Connection,
  run: fn(String, Signed, Signed) -> Nil,
) -> Nil {
  use admin <- company_people.with_administrator(db)
  let lead = sign_in(db, "Lena Lead")
  let member = sign_in(db, "Mike Member")
  let team = company_people.team_of(db, admin, member.person.id)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(db),
      scope: "team/" <> team,
      member: lead.person.id,
      role: Some(rights.Lead),
      seen: 0,
      person: admin,
    )
  run(team, lead, member)
}

pub fn a_lead_manages_a_role_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, _ <- with_team(db)
  let newcomer = sign_in(db, "Nina New")
  let path = "/teams/" <> team
  let assert #(200, list) = get(ctx, lead, "/teams")
  assert string.contains(list, "href=\"" <> path <> "\"")
  assert !string.contains(list, "Create team")
  let assert #(200, page) = get(ctx, lead, path)
  assert string.contains(page, "Mike Member")
  assert string.contains(page, "value=\"0:" <> newcomer.person.id <> "\"")
  let assert #(303, _) = give(ctx, lead, team, newcomer.person, "0", "member")
  assert may(db, newcomer, team, rights.Write) == Ok(Nil)
  let assert #(200, page) = get(ctx, lead, path)
  assert string.contains(page, "value=\"1:" <> newcomer.person.id <> "\"")
  let assert #(303, _) = give(ctx, lead, team, newcomer.person, "1", "lead")
  assert may(db, newcomer, team, rights.Publish) == Ok(Nil)
  let assert #(303, _) = give(ctx, lead, team, newcomer.person, "2", "none")
  assert may(db, newcomer, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, page) = get(ctx, lead, path)
  assert string.contains(page, "removed Nina New")
  assert string.contains(page, "made Nina New")
  assert string.contains(page, "Lena Lead")
  // A removed person can be added again from the list.
  assert string.contains(page, "value=\"3:" <> newcomer.person.id <> "\"")
}

pub fn a_member_and_an_outsider_cannot_manage_test() -> Nil {
  use ctx, db <- with_hub
  use team, _, member <- with_team(db)
  let outsider = sign_in(db, "Olga Outside")
  let path = "/teams/" <> team
  use who <- list.each([member, outsider])
  let unknown = get(ctx, who, "/teams/no-such-team")
  assert unknown.0 == 404
  assert get(ctx, who, path) == unknown
  assert get(ctx, who, "/teams/Not%20A%20Team") == unknown
  assert !string.contains(unknown.1, "Lena")
  assert give(ctx, who, team, outsider.person, "0", "lead") == unknown
  assert give(ctx, who, "no-such-team", outsider.person, "0", "lead") == unknown
  assert may(db, outsider, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, list) = get(ctx, who, "/teams")
  assert !string.contains(list, team)
  assert !string.contains(list, "Create team")
  assert post(ctx, who, "/teams", [#("team", support.fresh("t"))]) == unknown
}

pub fn access_to_a_team_is_recorded_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, member <- with_team(db)
  let path = "/teams/" <> team
  let mark = action_log_support.mark(db)
  let assert #(200, _) = get(ctx, lead, path)
  let assert #(404, _) = get(ctx, member, path)
  let assert #(404, _) = give(ctx, member, team, member.person, "1", "lead")
  let entries =
    action_log_support.after(db, mark)
    |> list.map(fn(entry: audit.RecordedAction) {
      let action = entry.action
      #(action.actor, action.name, action.target, action.outcome)
    })
  let by_member = audit.Person(member.person.id)
  assert entries
    == [
      #(
        audit.Person(lead.person.id),
        "team.read",
        "team/" <> team,
        audit.Allowed,
      ),
      #(by_member, "team.read", "team", audit.Denied),
      #(by_member, "role.changed", "team", audit.Denied),
    ]
}

pub fn a_stale_form_changes_nothing_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, member <- with_team(db)
  let assert #(303, _) = give(ctx, lead, team, member.person, "1", "lead")
  let assert #(409, page) = give(ctx, lead, team, member.person, "1", "none")
  assert string.contains(page, "Reload")
  assert may(db, member, team, rights.Publish) == Ok(Nil)
}

pub fn a_form_without_the_key_changes_nothing_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, member <- with_team(db)
  let fields = [#("member", "1:" <> member.person.id), #("role", "none")]
  use keys <- list.each([[], [#("csrf", "wrong")]])
  use path <- list.each(["/teams/" <> team, "/teams"])
  let request =
    simulate.request(Post, path)
    |> simulate.form_body(list.append(keys, [#("team", "x"), ..fields]))
  assert send(ctx, lead, request).0 == 403
  assert may(db, member, team, rights.Use) == Ok(Nil)
}

pub fn a_broken_form_changes_nothing_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, member <- with_team(db)
  let path = "/teams/" <> team
  use fields <- list.each([
    [],
    [#("member", member.person.id), #("role", "none")],
    [#("member", "x:" <> member.person.id), #("role", "none")],
    [#("member", "1:" <> member.person.id), #("role", "owner")],
  ])
  assert post(ctx, lead, path, fields).0 == 400
  assert may(db, member, team, rights.Use) == Ok(Nil)
}

pub fn a_disabled_or_unknown_person_gets_no_role_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, _ <- with_team(db)
  let gone = sign_in(db, "Gina Gone")
  let assert Ok(Nil) =
    people.disable(
      people.postgres(db),
      person_id: gone.person.id,
      by: audit.Installation,
    )
  let assert #(200, page) = get(ctx, lead, "/teams/" <> team)
  assert !string.contains(page, "Gina Gone")
  let assert #(422, _) = give(ctx, lead, team, gone.person, "0", "member")
  assert may(db, gone, team, rights.Use) == Error(rights.NotFound)
  let nobody = people.Person(..gone.person, id: support.fresh("nobody"))
  let assert #(422, _) = give(ctx, lead, team, nobody, "0", "member")
  let assert Ok(changes) =
    rights.list_roles(
      rights.postgres(db),
      scope: "team/" <> team,
      person: lead.person.id,
    )
  assert !list.any(changes, fn(change) {
    change.member == gone.person.id || change.member == nobody.id
  })
}

pub fn names_are_escaped_test() -> Nil {
  use ctx, db <- with_hub
  use team, lead, _ <- with_team(db)
  let evil = sign_in(db, "<script>alert(1)</script>")
  let path = "/teams/" <> team
  let assert #(200, offered) = get(ctx, lead, path)
  assert string.contains(offered, "&lt;script&gt;")
  assert !string.contains(offered, "<script>")
  let assert #(303, _) = give(ctx, lead, team, evil.person, "0", "member")
  let assert #(200, listed) = get(ctx, lead, path)
  assert string.contains(listed, "&lt;script&gt;")
  assert !string.contains(listed, "<script>")
}

pub fn an_administrator_creates_a_team_test() -> Nil {
  use ctx, db <- with_hub
  let admin = sign_in(db, "Ada Admin")
  let store = rights.postgres(db)
  let assert Ok(_) = rights.first_administrator(store, person: admin.person.id)
  let team = string.lowercase(support.fresh("web"))
  let assert #(200, list) = get(ctx, admin, "/teams")
  assert string.contains(list, "Create team")
  let assert #(303, _) = post(ctx, admin, "/teams", [#("team", team)])
  let assert #(200, page) = get(ctx, admin, "/teams/" <> team)
  assert string.contains(page, "No members")
  // They manage it without seeing into it.
  assert may(db, admin, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, list) = get(ctx, admin, "/teams")
  assert string.contains(list, "href=\"/teams/" <> team <> "\"")
  let assert #(422, _) = post(ctx, admin, "/teams", [#("team", "Not A Team")])
  let assert Ok(Nil) =
    rights.remove_person(store, member: admin.person.id, by: "installation")
  Nil
}

pub fn the_pages_need_a_session_and_keep_the_headers_test() -> Nil {
  use ctx, db <- with_hub
  let who = sign_in(db, "Hana Home")
  let anonymous = router.handle(simulate.request(Get, "/teams"), ctx)
  assert anonymous.status == 401
  let page =
    simulate.request(Get, "/teams")
    |> simulate.cookie("__Host-kumoren", who.cookie, wisp.PlainText)
    |> router.handle(ctx)
  assert response.get_header(page, "cache-control") == Ok("no-store")
  assert response.get_header(page, "content-security-policy")
    == Ok(
      "default-src 'none'; style-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
    )
  let assert #(200, home) = get(ctx, who, "/")
  assert string.contains(home, "href=\"/teams\"")
}

/// A lead would remove a member that they do not know, and could not add it
/// again.
pub fn a_program_of_the_team_is_no_member_to_manage_test() -> Nil {
  use ctx, db <- with_hub
  use admin <- company_people.with_administrator(db)
  let lead = sign_in(db, "Lena Lead")
  let team = company_people.team_of(db, admin, lead.person.id)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(db),
      scope: "team/" <> team,
      member: lead.person.id,
      role: Some(rights.Lead),
      seen: 1,
      person: admin,
    )
  let key = key_support.team_key(ctx, admin, team)
  let assert #(200, page) = get(ctx, lead, "/teams/" <> team)
  assert string.contains(page, "value=\"2:" <> lead.person.id <> "\"")
  assert !string.contains(page, "value=\"1:" <> key.principal <> "\"")
}
