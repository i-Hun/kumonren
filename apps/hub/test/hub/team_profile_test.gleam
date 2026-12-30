import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None}
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/support
import wisp/simulate

fn path(team: String) -> String {
  "/api/v1/teams/" <> team <> "/profile"
}

fn put(
  context: Context,
  lead: Browser,
  team: String,
  name: String,
  mark: String,
) -> #(Int, String) {
  session.ask(lead, Put, path(team))
  |> simulate.json_body(
    json.object([
      #("name", json.string(name)),
      #("mark", json.string(mark)),
    ]),
  )
  |> session.with_key(lead.form_key)
  |> support.send(context, _)
}

fn profile() -> decode.Decoder(#(String, String, String, Bool)) {
  use slug <- decode.field("slug", decode.string)
  use name <- decode.field("name", decode.string)
  use mark <- decode.field("mark", decode.string)
  use may_edit <- decode.field("may_edit", decode.bool)
  decode.success(#(slug, name, mark, may_edit))
}

pub fn only_a_team_lead_changes_its_profile_without_renaming_the_slug_test() -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    session.company(support.hub(database, None), "Profile Administrator")
  use <- company_people.appointed(database, admin_id)
  let #(_, lead, lead_id) = session.company(context, "Profile Lead")
  let #(_, member, member_id) = session.company(context, "Profile Member")
  let team = company_people.team_of(database, admin_id, member_id)
  let other = company_people.team_of(database, admin_id, lead_id)
  company_people.lead(database, admin_id, team, lead_id)

  let get = fn(who, address) {
    support.send(context, session.ask(who, Get, address))
  }
  let assert #(200, body) = get(member, path(team))
  assert json.parse(body, profile()) == Ok(#(team, team, "users", False))
  assert put(context, member, team, "Not allowed", "compass").0 == 404
  assert put(context, lead, team, "  ", "compass").0 == 422
  assert put(context, lead, team, "Research", "custom-icon").0 == 422
  let assert #(200, body) =
    put(context, lead, team, " Research & Development ", "flask-conical")
  let name = "Research & Development"
  assert json.parse(body, profile()) == Ok(#(team, name, "flask-conical", True))
  let assert #(200, body) = get(member, path(team))
  assert json.parse(body, profile())
    == Ok(#(team, name, "flask-conical", False))
  assert get(member, path(other)).0 == 404
  assert get(admin, path(team)) == get(admin, path("no-such-team"))
  assert get(admin, path(team)).0 == 404
  assert put(context, admin, team, "Not allowed", "compass").0 == 404

  let profiles = decode.at(["teams"], decode.list(profile()))
  let assert #(200, body) = get(admin, "/api/v1/team-profiles")
  assert json.parse(body, profiles) == Ok([])
  let assert #(200, body) = get(lead, "/api/v1/team-profiles")
  let assert Ok(teams) = json.parse(body, profiles)
  assert list.length(teams) == 2
  assert list.contains(teams, #(team, name, "flask-conical", True))
  assert list.contains(teams, #(other, other, "users", False))
}
