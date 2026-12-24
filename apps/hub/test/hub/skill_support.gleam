//// Requests and skills for the tests of the skill API. The token of the API is
//// the one of the local user.

import gleam/http.{type Method, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import hub/company_people.{someone}
import hub/context.{type Context}
import hub/openapi
import hub/support
import people
import pog
import registry
import rights
import skill_hub
import wisp.{type Request}
import wisp/simulate

/// The own scope of the local user, where they may do every step.
pub const mine = "personal/local"

pub type Skills {
  Skills(
    context: Context,
    /// A name that no skill of the local user has yet.
    name: String,
    /// A team in which the local user is a member and not a lead.
    team: String,
    /// A team in which the local user is not. It has a skill of this name, in
    /// use.
    foreign: String,
    /// The digest of that skill.
    foreign_sha256: String,
  )
}

/// Runs while the local user is not an administrator, so in `company` they use
/// skills and do not write them.
pub fn with_skills(run: fn(Skills) -> Nil) -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  use <- not_of_the_company(db, admin)
  let team = company_people.team_of(db, admin, people.local_user.id)
  let foreign = company_people.team_of(db, admin, someone(db, "Stranger").id)
  let name = support.fresh("s")
  let foreign = "team/" <> foreign
  run(Skills(
    context: support.hub(db, None),
    name:,
    team: "team/" <> team,
    foreign:,
    foreign_sha256: theirs(db, foreign, name),
  ))
}

/// Another test may have made the local user the first administrator. Then
/// somebody else takes their place for this run and gives it back.
fn not_of_the_company(
  db: pog.Connection,
  admin: String,
  run: fn() -> Nil,
) -> Nil {
  let local = people.local_user.id
  case admin == local {
    False -> run()
    True -> {
      let other = someone(db, "Second").id
      lead(db, member: other, role: Some(rights.Lead), by: local)
      lead(db, member: local, role: None, by: other)
      run()
      lead(db, member: local, role: Some(rights.Lead), by: other)
      lead(db, member: other, role: None, by: local)
    }
  }
}

fn lead(
  db: pog.Connection,
  member member: String,
  role role: option.Option(rights.Role),
  by by: String,
) -> Nil {
  let store = rights.postgres(db)
  let assert Ok(changes) =
    rights.list_roles(store, scope: "company", person: by)
  let seen = list.count(changes, fn(change) { change.member == member })
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member:,
      role:,
      seen:,
      person: by,
    )
  Nil
}

/// A published skill in use that somebody else wrote, and its digest.
fn theirs(db: pog.Connection, scope: String, name: String) -> String {
  let store = skill_hub.postgres(db)
  let files = [
    skill_hub.File("SKILL.md", instructions(name, "Words of the others.")),
  ]
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files:,
      seen: None,
      person: "other",
    )
  let assert Ok(found) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  let step = fn(step) {
    let assert Ok(_) =
      skill_hub.change_state(
        store,
        scopes: [scope],
        scope:,
        name:,
        version: 1,
        sha256: found.sha256,
        step:,
        person: "other",
      )
    Nil
  }
  step(registry.Submit)
  step(registry.Publish)
  let assert Ok(_) =
    registry.move_label(
      registry.postgres(db),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version: 1,
      seen: 0,
      person: "other",
    )
  found.sha256
}

pub fn call(method: Method, path: String, scope: String) -> Request {
  simulate.request(method, "/api/v1/skills" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> request.set_query([#("scope", scope)])
}

pub fn with_json(request: Request, body: List(#(String, Json))) -> Request {
  simulate.json_body(request, json.object(body))
}

pub fn files(text: String) -> List(#(String, Json)) {
  let file =
    json.object([
      #("path", json.string("SKILL.md")),
      #("text", json.string(text)),
    ])
  [#("files", json.preprocessed_array([file]))]
}

pub fn instructions(name: String, body: String) -> String {
  "---\nname: "
  <> name
  <> "\ndescription: Reconciles invoices.\n---\n"
  <> body
  <> "\n"
}

pub fn save_request(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> Request {
  call(Put, "/" <> skills.name <> "/versions/" <> version, scope)
  |> with_json(files(instructions(skills.name, text)))
}

pub fn step_request(
  skills: Skills,
  scope: String,
  version: String,
  step: String,
  sha256: String,
) -> Request {
  call(Post, "/" <> skills.name <> "/versions/" <> version <> "/steps", scope)
  |> with_json([
    #("step", json.string(step)),
    #("sha256", json.string(sha256)),
  ])
}

pub fn use_request(
  skills: Skills,
  scope: String,
  version: Int,
  moves: Int,
) -> Request {
  call(Put, "/" <> skills.name <> "/in-use", scope)
  |> with_json([#("version", json.int(version)), #("moves", json.int(moves))])
}

pub fn send(skills: Skills, request: Request) -> #(Int, String) {
  support.send(skills.context, request)
}

/// Saves a draft and gives its digest.
pub fn draft(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> String {
  let assert #(200, _) =
    send(skills, save_request(skills, scope, version, text))
  digest(skills, scope, version)
}

pub fn digest(skills: Skills, scope: String, version: String) -> String {
  let assert #(200, shown) =
    send(
      skills,
      call(Get, "/" <> skills.name <> "/versions/" <> version, scope),
    )
  let assert openapi.Text(sha256) = openapi.at(openapi.parse(shown), ["sha256"])
  sha256
}

pub fn submitted(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> String {
  let sha256 = draft(skills, scope, version, text)
  let assert #(200, _) =
    send(skills, step_request(skills, scope, version, "submit", sha256))
  sha256
}

pub fn published(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> Nil {
  let sha256 = submitted(skills, scope, version, text)
  let assert #(200, _) =
    send(skills, step_request(skills, scope, version, "publish", sha256))
  Nil
}
