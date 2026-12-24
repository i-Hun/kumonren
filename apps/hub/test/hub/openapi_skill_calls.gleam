//// The calls of the operations on skills: success and each error.

import gleam/http.{Get, Post, Put}
import gleam/http/request as http_request
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls.{covered, expect, raw, without_token}
import hub/skill_support.{
  type Skills, Skills, call, draft, files, mine, published, save_request, send,
  step_request, submitted, use_request, with_json, with_skills,
}
import hub/support
import registry
import wisp.{type Request}
import wisp/simulate

pub fn skill_operation(of: Operation) {
  use skills <- with_skills
  case of.method, of.path {
    Get, "/api/v1/skills" -> index(of, skills)
    Get, "/api/v1/skills/{name}" -> read(of, skills)
    Get, "/api/v1/skills/{name}/history" -> history(of, skills)
    Put, "/api/v1/skills/{name}/in-use" -> put_in_use(of, skills)
    Get, "/api/v1/skills/{name}/versions/{version}" -> version(of, skills)
    Put, "/api/v1/skills/{name}/versions/{version}" -> save(of, skills)
    Post, "/api/v1/skills/{name}/versions/{version}/steps" -> step(of, skills)
    _, path -> panic as { "no calls test for " <> path }
  }
}

/// The two statuses of a database that fails.
pub fn failures(
  of: Operation,
  skills: Skills,
  request: Request,
) -> List(#(Int, String)) {
  let away = {
    use context <- broken.database_away(skills.context)
    expect(context, of, 503, request)
  }
  let defect = {
    use context <- broken.database_defect(skills.context)
    expect(context, of, 500, request)
  }
  [away, defect]
}

fn index(of: Operation, skills: Skills) {
  published(skills, mine, "1", "Read the table.")
  let assert #(200, _) = send(skills, use_request(skills, mine, 1, 0))
  let _ = draft(skills, skills.team, "1", "Of the team.")
  let request =
    call(Get, "", mine)
    |> http_request.set_query([#("words", skills.name)])
  let shown = expect(skills.context, of, 200, request)
  assert string.contains(shown.1, "\"in_use\":[{\"scope\":\"" <> mine <> "\"")
  assert string.contains(shown.1, "\"scope\":\"" <> skills.team <> "\"")
  covered(of, [
    shown,
    expect(skills.context, of, 401, without_token(request)),
    ..failures(of, skills, request)
  ])
}

fn read(of: Operation, skills: Skills) {
  published(skills, mine, "1", "The published words.")
  let assert #(200, _) = send(skills, use_request(skills, mine, 1, 0))
  let _ = draft(skills, mine, "2", "Not ready yet.")
  let request = call(Get, "/" <> skills.name, mine)
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let shown = ask(200, request)
  assert string.contains(shown.1, "The published words.")
  assert !string.contains(shown.1, "Not ready yet.")
  // Somebody else's skill looks like one that nobody wrote.
  let hidden = ask(404, call(Get, "/" <> skills.name, skills.foreign))
  assert hidden == ask(404, call(Get, "/" <> support.fresh("s"), mine))
  // A version that was published past the check.
  let unchecked = support.fresh("u")
  let store = registry.postgres(skills.context.db)
  let record = registry.Record(mine, registry.Skill, unchecked)
  let assert Ok(_) =
    registry.save_draft(
      store,
      scopes: [mine],
      record:,
      version: 1,
      body: "never checked",
      seen: None,
      person: "local",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      store,
      scopes: [mine],
      record:,
      selector: registry.Numbered(1),
    )
  let assert Ok(_) =
    registry.change_state(
      store,
      scopes: [mine],
      record:,
      version: 1,
      sha256: version.sha256,
      step: registry.Submit,
      person: "local",
    )
  let assert Ok(_) =
    registry.change_state(
      store,
      scopes: [mine],
      record:,
      version: 1,
      sha256: version.sha256,
      step: registry.Publish,
      person: "local",
    )
  let assert Ok(_) =
    registry.move_label(
      store,
      scopes: [mine],
      record:,
      label: "production",
      version: 1,
      seen: 0,
      person: "local",
    )
  covered(of, [
    shown,
    hidden,
    ask(409, call(Get, "/" <> unchecked, mine)),
    ask(401, without_token(request)),
    ask(422, http_request.set_query(request, [])),
    ask(422, call(Get, "/" <> skills.name, "not a scope")),
    ..failures(of, skills, request)
  ])
}

fn history(of: Operation, skills: Skills) {
  published(skills, mine, "1", "Read the table.")
  let _ = draft(skills, skills.team, "1", "Of the team.")
  let request = call(Get, "/" <> skills.name <> "/history", mine)
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let shown = ask(200, request)
  assert string.contains(shown.1, "\"state\":\"published\"")
  assert string.contains(shown.1, "\"in_use\":null")
  assert string.contains(shown.1, "\"may_publish\":true")
  let used = ask(403, call(Get, "/" <> skills.name <> "/history", "company"))
  let member =
    ask(200, call(Get, "/" <> skills.name <> "/history", skills.team))
  assert string.contains(member.1, "\"may_publish\":false")
  covered(of, [
    shown,
    used,
    ask(401, without_token(request)),
    ask(404, call(Get, "/" <> skills.name <> "/history", skills.foreign)),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn version(of: Operation, skills: Skills) {
  let assert #(200, _) =
    send(skills, save_request(skills, mine, "1", "Read the table."))
  let path = "/" <> skills.name <> "/versions/1"
  let request = call(Get, path, mine)
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let shown = ask(200, request)
  assert string.contains(shown.1, "\"findings\":[]")
  covered(of, [
    shown,
    ask(401, without_token(request)),
    ask(403, call(Get, path, "company")),
    ask(404, call(Get, path, skills.foreign)),
    ask(422, call(Get, "/" <> skills.name <> "/versions/one", mine)),
    ..failures(of, skills, request)
  ])
}

fn save(of: Operation, skills: Skills) {
  let request = save_request(skills, mine, "1", "Read the table.")
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let path = "/" <> skills.name <> "/versions/1"
  let stored = ask(200, request)
  assert stored.1 == "{\"replayed\":false}"
  assert ask(200, request).1 == "{\"replayed\":true}"
  let named =
    call(Put, "/Invoices/versions/1", mine)
    |> with_json(files("x"))
  covered(of, [
    stored,
    ask(400, raw(call(Put, path, mine), "{")),
    ask(401, without_token(request)),
    ask(403, save_request(skills, "company", "1", "Mine now.")),
    ask(404, save_request(skills, skills.foreign, "1", "Mine now.")),
    ask(409, save_request(skills, mine, "5", "Too far.")),
    ask(413, save_request(skills, mine, "1", string.repeat("a", 3_500_000))),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, named),
    ask(422, call(Put, path, mine) |> with_json([])),
    ..failures(of, skills, request)
  ])
}

fn step(of: Operation, skills: Skills) {
  let sha256 = draft(skills, mine, "1", "Read the table.")
  let request = step_request(skills, mine, "1", "submit", sha256)
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let path = "/" <> skills.name <> "/versions/1/steps"
  let early = ask(409, step_request(skills, mine, "1", "publish", sha256))
  let taken = ask(200, request)
  // A member sends to review and cannot publish.
  let theirs = submitted(skills, skills.team, "1", "Of the team.")
  let publish = step_request(skills, skills.team, "1", "publish", theirs)
  let denied = ask(403, publish)
  // A text without its front matter does not pass.
  let loose = Skills(..skills, name: support.fresh("s"))
  let assert #(200, _) =
    send(
      loose,
      call(Put, "/" <> loose.name <> "/versions/1", mine)
        |> with_json(files("No front matter.")),
    )
  let assert #(200, shown) =
    send(loose, call(Get, "/" <> loose.name <> "/versions/1", mine))
  let assert openapi.Text(unfit) = openapi.at(openapi.parse(shown), ["sha256"])
  let refused = ask(422, step_request(loose, mine, "1", "submit", unfit))
  assert string.contains(refused.1, "check_failed")
  covered(of, [
    early,
    taken,
    denied,
    refused,
    ask(400, raw(call(Post, path, mine), "{")),
    ask(401, without_token(request)),
    ask(404, step_request(skills, skills.foreign, "1", "submit", sha256)),
    ask(413, step_request(skills, mine, "1", string.repeat("a", 200_000), "")),
    ask(415, simulate.string_body(request, "Hello")),
    ..failures(of, skills, request)
  ])
}

fn put_in_use(of: Operation, skills: Skills) {
  published(skills, mine, "1", "Read the table.")
  published(skills, mine, "2", "Read both tables.")
  let request = use_request(skills, mine, 1, 0)
  let ask = fn(status, request) { expect(skills.context, of, status, request) }
  let path = "/" <> skills.name <> "/in-use"
  let used = ask(200, request)
  // Somebody who still sees the label at no move looks again.
  let late = ask(409, use_request(skills, mine, 2, 0))
  assert string.contains(late.1, "label_moved")
  covered(of, [
    used,
    late,
    ask(400, raw(call(Put, path, mine), "{")),
    ask(401, without_token(request)),
    ask(403, use_request(skills, skills.team, 1, 0)),
    ask(404, use_request(skills, skills.foreign, 1, 0)),
    ask(
      413,
      call(Put, path, mine)
        |> with_json([#("x", json.string(string.repeat("a", 200_000)))]),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}
