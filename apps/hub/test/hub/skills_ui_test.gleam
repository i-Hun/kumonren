//// Skills in the browser, through the router, with people of a company.

import gleam/bit_array
import gleam/crypto
import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/router
import hub/support
import people.{type Person}
import pog
import rights
import skill_hub
import wisp
import wisp/simulate

type Signed {
  Signed(person: Person, cookie: String)
}

/// A team with its lead and a member, and somebody outside it.
type Team {
  Team(
    ctx: Context,
    lead: Signed,
    member: Signed,
    outsider: Signed,
    /// The path of a skill of the team that nobody has written yet.
    path: String,
    name: String,
    db: pog.Connection,
  )
}

fn provider(name: String) -> people.Provider {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name:, refresh_token: None)
  people.custom_provider(
    issuer: "https://login.example",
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
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
    )
  Signed(person:, cookie:)
}

fn with_team(run: fn(Team) -> Nil) -> Nil {
  use db <- support.with_database
  let company = Some(provider("nobody"))
  let ctx = Context(..support.hub(db, None), company:)
  use admin <- company_people.with_administrator(db)
  let lead = sign_in(db, "Lena Lead")
  let member = sign_in(db, "Mike Member")
  let outsider = sign_in(db, "Olga Outside")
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
  let name = support.fresh("invoices")
  let path = "/skills/team/" <> team <> "/" <> name
  run(Team(ctx:, lead:, member:, outsider:, path:, name:, db:))
}

fn send(team: Team, who: Signed, request: wisp.Request) -> #(Int, String) {
  let response =
    request
    |> simulate.cookie("__Host-kumoren", who.cookie, wisp.PlainText)
    |> router.handle(team.ctx)
  #(response.status, simulate.read_body(response))
}

fn get(team: Team, who: Signed, path: String) -> #(Int, String) {
  send(team, who, simulate.request(Get, path))
}

fn post(
  team: Team,
  who: Signed,
  path: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let fields = [#("csrf", people.form_key(who.cookie)), ..fields]
  send(team, who, simulate.request(Post, path) |> simulate.form_body(fields))
}

/// The value of a hidden field of the form that sends `action`.
fn hidden(page: String, action: String, name: String) -> String {
  let assert Ok(#(_, form)) =
    string.split_once(
      page,
      "name=\"action\" type=\"hidden\" value=\"" <> action <> "\"",
    )
  let assert Ok(#(_, rest)) =
    string.split_once(form, "name=\"" <> name <> "\" type=\"hidden\" value=\"")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

fn instructions(name: String, body: String) -> String {
  "---\r\nname: "
  <> name
  <> "\r\ndescription: Reconciles invoices.\r\n---\r\n"
  <> body
  <> "\r\n"
}

/// Saves the text as version `version`, the draft that the person saw.
fn save(
  team: Team,
  who: Signed,
  version: String,
  seen: String,
  body: String,
) -> #(Int, String) {
  post(team, who, team.path, [
    #("action", "save"),
    #("version", version),
    #("seen", seen),
    #("path", "SKILL.md"),
    #("text", instructions(team.name, body)),
    #("path", ""),
    #("text", ""),
  ])
}

/// The person presses the button of `action` as their page shows it.
fn press(
  team: Team,
  who: Signed,
  action: String,
  version: String,
  names: List(String),
) -> #(Int, String) {
  let #(_, page) = get(team, who, team.path)
  let fields = list.map(names, fn(name) { #(name, hidden(page, action, name)) })
  post(team, who, team.path, [
    #("action", action),
    #("version", version),
    ..fields
  ])
}

fn publish(team: Team, version: String, body: String) -> Nil {
  let assert #(303, _) = save(team, team.member, version, "", body)
  let assert #(303, _) = press(team, team.member, "submit", version, ["sha256"])
  let assert #(303, _) =
    press(team, team.lead, "publish", version, ["sha256", "moves"])
  Nil
}

pub fn a_skill_goes_from_draft_to_use_test() {
  use team <- with_team
  let text = "Read </textarea><script>alert(1)</script>"
  let assert #(303, _) = save(team, team.member, "1", "", text)
  let assert #(200, draft) = get(team, team.member, team.path)
  assert string.contains(draft, "Draft: version 1")
  // The text of a person stays text.
  assert !string.contains(draft, "<script>")
  let assert #(303, _) = press(team, team.member, "submit", "1", ["sha256"])
  let assert #(200, waiting) = get(team, team.member, team.path)
  assert string.contains(waiting, "A lead of the team publishes")
  assert !string.contains(waiting, "value=\"publish\"")
  let assert #(303, _) =
    press(team, team.lead, "publish", "1", ["sha256", "moves"])
  let assert #(200, used) = get(team, team.member, team.path)
  assert string.contains(used, "Version 1 — published, in use")
  assert string.contains(used, "Start version 2")
  assert !string.contains(used, "<script>")
  let assert #(200, list) =
    get(team, team.member, "/skills?words=" <> team.name)
  assert string.contains(list, "href=\"" <> team.path <> "\"")
  assert string.contains(list, "Reconciles invoices.")
}

pub fn an_outsider_learns_nothing_of_a_team_skill_test() {
  use team <- with_team
  publish(team, "1", "Read the table.")
  let unknown =
    get(team, team.outsider, "/skills/team/no-such-team/no-such-skill")
  assert unknown.0 == 404
  assert get(team, team.outsider, team.path) == unknown
  let assert #(200, list) =
    get(team, team.outsider, "/skills?words=" <> team.name)
  assert !string.contains(list, team.path)
  assert save(team, team.outsider, "2", "", "Mine now.") == unknown
  let assert #(200, page) = get(team, team.member, team.path)
  assert !string.contains(page, "Mine now.")
}

pub fn a_member_cannot_publish_test() {
  use team <- with_team
  let assert #(303, _) = save(team, team.member, "1", "", "Read the table.")
  let assert #(303, _) = press(team, team.member, "submit", "1", ["sha256"])
  let assert #(200, page) = get(team, team.lead, team.path)
  let digest = hidden(page, "publish", "sha256")
  use action <- list.each(["publish", "reject", "use"])
  let fields = [
    #("action", action),
    #("version", "1"),
    #("sha256", digest),
    #("moves", "0"),
  ]
  assert post(team, team.member, team.path, fields).0 == 403
  let assert #(200, page) = get(team, team.lead, team.path)
  assert string.contains(page, "In review: version 1")
}

pub fn a_text_that_fails_the_check_stays_a_draft_test() {
  use team <- with_team
  let assert #(303, _) = save(team, team.member, "1", "", "Read the table.")
  let assert #(200, page) = get(team, team.member, team.path)
  let assert #(303, _) =
    post(team, team.member, team.path, [
      #("action", "save"),
      #("version", "1"),
      #("seen", hidden(page, "save", "seen")),
      #("path", "SKILL.md"),
      #("text", "no front matter"),
    ])
  let assert #(422, refused) =
    press(team, team.member, "submit", "1", ["sha256"])
  assert string.contains(refused, "no front matter")
  let assert #(200, page) = get(team, team.member, team.path)
  assert string.contains(page, "Version 1 — draft")
}

pub fn an_older_version_can_be_used_again_test() {
  use team <- with_team
  publish(team, "1", "The first words.")
  publish(team, "2", "The second words.")
  let assert #(200, page) = get(team, team.lead, team.path)
  assert string.contains(page, "Version 2 — published, in use")
  let assert #(303, _) = press(team, team.lead, "use", "1", ["moves"])
  let assert #(200, page) = get(team, team.lead, team.path)
  assert string.contains(page, "Version 1 — published, in use")
  assert string.contains(page, "In use: version 1")
}

pub fn a_form_without_the_key_changes_nothing_test() {
  use team <- with_team
  let request =
    simulate.request(Post, team.path)
    |> simulate.form_body([
      #("action", "save"),
      #("version", "1"),
      #("seen", ""),
      #("path", "SKILL.md"),
      #("text", "x"),
    ])
  assert send(team, team.member, request).0 == 403
  assert get(team, team.member, team.path).0 == 404
}

pub fn a_shared_skill_shows_only_the_version_in_use_test() {
  use team <- with_team
  publish(team, "1", "The published words.")
  let assert #(303, _) = save(team, team.member, "2", "", "Not ready yet.")
  let assert ["", "skills", "team", scope, name] = string.split(team.path, "/")
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(team.db),
      scopes: ["team/" <> scope],
      scope: "team/" <> scope,
      name:,
      with: "personal/" <> team.outsider.person.id,
      given: True,
      seen: 0,
      person: team.lead.person.id,
    )
  let assert #(200, page) = get(team, team.outsider, team.path)
  assert string.contains(page, "The published words.")
  assert !string.contains(page, "Not ready yet.")
  assert !string.contains(page, "<form")
  let assert #(200, list) =
    get(team, team.outsider, "/skills?words=" <> team.name)
  assert string.contains(list, "href=\"" <> team.path <> "\"")
}

pub fn a_refused_save_shows_the_text_again_test() {
  use team <- with_team
  let assert #(303, _) = save(team, team.member, "1", "", "The first words.")
  // Somebody else's page is older than the draft.
  let assert #(409, page) = save(team, team.lead, "1", "old", "Mine instead.")
  assert string.contains(page, "Mine instead.")
  let assert #(200, page) = get(team, team.member, team.path)
  assert !string.contains(page, "Mine instead.")
}

pub fn a_name_that_cannot_pass_is_refused_at_once_test() {
  use team <- with_team
  let assert ["", "skills", "team", scope, _] = string.split(team.path, "/")
  use name <- list.each(["a/b", "Invoices"])
  let fields = [
    #("scope", "team/" <> scope),
    #("name", name),
    #("text", "Keep me."),
  ]
  let assert #(422, page) = post(team, team.member, "/skills", fields)
  assert string.contains(page, "A name is up to 64")
  assert string.contains(page, "Keep me.")
}

pub fn a_publish_that_cannot_move_the_label_says_so_test() {
  use team <- with_team
  publish(team, "1", "The first words.")
  let assert #(303, _) = save(team, team.member, "2", "", "The second words.")
  let assert #(303, _) = press(team, team.member, "submit", "2", ["sha256"])
  let assert #(200, page) = get(team, team.lead, team.path)
  // As on a page that is older than the last move of the label.
  let fields = [
    #("action", "publish"),
    #("version", "2"),
    #("sha256", hidden(page, "publish", "sha256")),
    #("moves", "0"),
  ]
  let assert #(409, said) = post(team, team.lead, team.path, fields)
  assert string.contains(said, "is published")
  let assert #(200, page) = get(team, team.lead, team.path)
  assert string.contains(page, "Version 1 — published, in use")
  assert string.contains(page, "Version 2 — published")
}

pub fn an_empty_first_line_stays_test() {
  use team <- with_team
  let assert #(303, _) =
    post(team, team.member, team.path, [
      #("action", "save"),
      #("version", "1"),
      #("seen", ""),
      #("path", "notes.md"),
      #("text", "\r\nsecond line"),
    ])
  let assert #(200, page) = get(team, team.member, team.path)
  assert string.contains(page, ">\n\nsecond line</textarea>")
}
