//// The calls of the operations on skills: success and each error.

import ffi
import gleam/http.{Get, Post, Put}
import gleam/http/request as http_request
import gleam/int
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/agent_support
import hub/autonomy
import hub/context.{Context}
import hub/delegation_support as turns
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/skill_packages
import hub/skill_source.{Sources}
import hub/skill_support.{type Skills, Skills}
import hub/support
import registry
import wisp.{type Request}
import wisp/simulate

pub fn skill_operation(of: Operation) -> Nil {
  use skills <- skill_support.with_skills
  case of.method, of.path {
    Get, "/api/v1/skills" -> index(of, skills)
    Get, "/api/v1/skills/{name}" -> read(of, skills)
    Get, "/api/v1/skills/{name}/history" -> history(of, skills)
    Put, "/api/v1/skills/{name}/history/archive-creation" ->
      archive_creation(of, skills)
    Put, "/api/v1/skills/{name}/in-use" -> put_in_use(of, skills)
    Put, "/api/v1/skills/{name}/retired" -> retired(of, skills)
    Get, "/api/v1/skills/{name}/versions/{version}" -> version(of, skills)
    Put, "/api/v1/skills/{name}/versions/{version}" -> save(of, skills)
    Post, "/api/v1/skills/{name}/versions/{version}/steps" -> step(of, skills)
    Get, "/api/v1/skill-imports" -> imports(of, skills)
    Post, "/api/v1/skill-imports" -> import_package(of, skills)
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
    openapi_calls.expect(context, of, 503, request)
  }
  let defect = {
    use context <- broken.database_defect(skills.context)
    openapi_calls.expect(context, of, 500, request)
  }
  [away, defect]
}

fn index(of: Operation, skills: Skills) -> Nil {
  skill_support.published(skills, skill_support.mine, "1", "Read the table.")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.use_request(skills, skill_support.mine, 1, 0),
    )
  let _ = skill_support.draft(skills, skills.team, "1", "Of the team.")
  let request =
    skill_support.call(Get, "", skill_support.mine)
    |> http_request.set_query([#("words", skills.name)])
  let shown = openapi_calls.expect(skills.context, of, 200, request)
  assert string.contains(
    shown.1,
    "\"in_use\":[{\"scope\":\"" <> skill_support.mine <> "\"",
  )
  assert string.contains(shown.1, "\"agent\":false")
  assert string.contains(shown.1, "\"scope\":\"" <> skills.team <> "\"")
  let missing =
    http_request.set_query(request, [#("team", support.fresh("missing"))])
  openapi_calls.covered(of, [
    shown,
    openapi_calls.expect(skills.context, of, 404, missing),
    openapi_calls.expect(
      skills.context,
      of,
      401,
      openapi_calls.without_token(request),
    ),
    ..failures(of, skills, request)
  ])
}

fn read(of: Operation, skills: Skills) -> Nil {
  skill_support.published(
    skills,
    skill_support.mine,
    "1",
    "The published words.",
  )
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.use_request(skills, skill_support.mine, 1, 0),
    )
  let _ = skill_support.draft(skills, skill_support.mine, "2", "Not ready yet.")
  let request = skill_support.call(Get, "/" <> skills.name, skill_support.mine)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let shown = ask(200, request)
  assert string.contains(shown.1, "The published words.")
  assert !string.contains(shown.1, "Not ready yet.")
  // Somebody else's skill looks like one that nobody wrote.
  let hidden =
    ask(404, skill_support.call(Get, "/" <> skills.name, skills.foreign))
  assert hidden
    == ask(
      404,
      skill_support.call(Get, "/" <> support.fresh("s"), skill_support.mine),
    )
  // A version that was published past the check.
  let unchecked = support.fresh("u")
  let store = registry.postgres(skills.context.database)
  let record = registry.Record(skill_support.mine, registry.Skill, unchecked)
  let assert Ok(_) =
    registry.save_draft(
      store,
      scopes: [skill_support.mine],
      record:,
      version: 1,
      body: "never checked",
      seen: None,
      person: "local",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      store,
      scopes: [skill_support.mine],
      record:,
      selector: registry.Numbered(1),
    )
  let assert Ok(_) =
    registry.change_state(
      store,
      scopes: [skill_support.mine],
      record:,
      version: 1,
      sha256: version.sha256,
      step: registry.Submit,
      person: "local",
    )
  let assert Ok(_) =
    registry.change_state(
      store,
      scopes: [skill_support.mine],
      record:,
      version: 1,
      sha256: version.sha256,
      step: registry.Publish,
      person: "local",
    )
  let assert Ok(_) =
    registry.move_label(
      store,
      scopes: [skill_support.mine],
      record:,
      label: "production",
      version: 1,
      seen: 0,
      person: "local",
    )
  openapi_calls.covered(of, [
    shown,
    hidden,
    ask(409, skill_support.call(Get, "/" <> unchecked, skill_support.mine)),
    ask(401, openapi_calls.without_token(request)),
    ask(422, http_request.set_query(request, [])),
    ask(422, skill_support.call(Get, "/" <> skills.name, "not a scope")),
    ..failures(of, skills, request)
  ])
}

fn history(of: Operation, skills: Skills) -> Nil {
  skill_support.published(skills, skill_support.mine, "1", "Read the table.")
  let _ = skill_support.draft(skills, skills.team, "1", "Of the team.")
  let request =
    skill_support.call(
      Get,
      "/" <> skills.name <> "/history",
      skill_support.mine,
    )
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let shown = ask(200, request)
  assert string.contains(shown.1, "\"state\":\"published\"")
  assert string.contains(shown.1, "\"in_use\":null")
  assert string.contains(shown.1, "\"may_publish\":true")
  let used =
    ask(
      403,
      skill_support.call(Get, "/" <> skills.name <> "/history", "company"),
    )
  let member =
    ask(
      200,
      skill_support.call(Get, "/" <> skills.name <> "/history", skills.team),
    )
  assert string.contains(member.1, "\"may_publish\":false")
  openapi_calls.covered(of, [
    shown,
    used,
    ask(401, openapi_calls.without_token(request)),
    ask(
      404,
      skill_support.call(Get, "/" <> skills.name <> "/history", skills.foreign),
    ),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn version(of: Operation, skills: Skills) -> Nil {
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.save_request(
        skills,
        skill_support.mine,
        "1",
        "Read the table.",
      ),
    )
  let path = "/" <> skills.name <> "/versions/1"
  let request = skill_support.call(Get, path, skill_support.mine)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let shown = ask(200, request)
  assert string.contains(shown.1, "\"findings\":[]")
  openapi_calls.covered(of, [
    shown,
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_support.call(Get, path, "company")),
    ask(404, skill_support.call(Get, path, skills.foreign)),
    ask(
      422,
      skill_support.call(
        Get,
        "/" <> skills.name <> "/versions/one",
        skill_support.mine,
      ),
    ),
    ..failures(of, skills, request)
  ])
}

fn save(of: Operation, skills: Skills) -> Nil {
  let request =
    skill_support.save_request(
      skills,
      skill_support.mine,
      "1",
      "Read the table.",
    )
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let path = "/" <> skills.name <> "/versions/1"
  let stored = ask(200, request)
  assert stored.1 == "{\"replayed\":false}"
  assert ask(200, request).1 == "{\"replayed\":true}"
  let named =
    skill_support.call(Put, "/Invoices/versions/1", skill_support.mine)
    |> skill_support.with_json(skill_support.files("x"))
  openapi_calls.covered(of, [
    stored,
    ask(
      400,
      openapi_calls.raw(skill_support.call(Put, path, skill_support.mine), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_support.save_request(skills, "company", "1", "Mine now.")),
    ask(
      404,
      skill_support.save_request(skills, skills.foreign, "1", "Mine now."),
    ),
    ask(
      409,
      skill_support.save_request(skills, skill_support.mine, "5", "Too far."),
    ),
    ask(
      413,
      skill_support.save_request(
        skills,
        skill_support.mine,
        "1",
        string.repeat("a", 3_500_000),
      ),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, named),
    ask(
      422,
      skill_support.call(Put, path, skill_support.mine)
        |> skill_support.with_json([]),
    ),
    ..failures(of, skills, request)
  ])
}

fn step(of: Operation, skills: Skills) -> Nil {
  let sha256 =
    skill_support.draft(skills, skill_support.mine, "1", "Read the table.")
  let request =
    skill_support.step_request(
      skills,
      skill_support.mine,
      "1",
      "submit",
      sha256,
    )
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let path = "/" <> skills.name <> "/versions/1/steps"
  let early =
    ask(
      409,
      skill_support.step_request(
        skills,
        skill_support.mine,
        "1",
        "publish",
        sha256,
      ),
    )
  let taken = ask(200, request)
  // A member sends to review and cannot publish.
  let theirs = skill_support.submitted(skills, skills.team, "1", "Of the team.")
  let publish =
    skill_support.step_request(skills, skills.team, "1", "publish", theirs)
  let denied = ask(403, publish)
  // A text without its front matter does not pass.
  let loose = Skills(..skills, name: support.fresh("s"))
  let assert #(200, _) =
    skill_support.send(
      loose,
      skill_support.call(
        Put,
        "/" <> loose.name <> "/versions/1",
        skill_support.mine,
      )
        |> skill_support.with_json(skill_support.files("No front matter.")),
    )
  let assert #(200, shown) =
    skill_support.send(
      loose,
      skill_support.call(
        Get,
        "/" <> loose.name <> "/versions/1",
        skill_support.mine,
      ),
    )
  let assert openapi.Text(unfit) = openapi.at(openapi.parse(shown), ["sha256"])
  let refused =
    ask(
      422,
      skill_support.step_request(
        loose,
        skill_support.mine,
        "1",
        "submit",
        unfit,
      ),
    )
  assert string.contains(refused.1, "check_failed")
  openapi_calls.covered(of, [
    early,
    taken,
    denied,
    refused,
    ask(
      400,
      openapi_calls.raw(skill_support.call(Post, path, skill_support.mine), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(
      404,
      skill_support.step_request(skills, skills.foreign, "1", "submit", sha256),
    ),
    ask(
      413,
      skill_support.step_request(
        skills,
        skill_support.mine,
        "1",
        string.repeat("a", 200_000),
        "",
      ),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ..failures(of, skills, request)
  ])
}

fn put_in_use(of: Operation, skills: Skills) -> Nil {
  skill_support.published(skills, skill_support.mine, "1", "Read the table.")
  skill_support.published(skills, skill_support.mine, "2", "Read both tables.")
  let request = skill_support.use_request(skills, skill_support.mine, 1, 0)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let path = "/" <> skills.name <> "/in-use"
  let used = ask(200, request)
  // Somebody who still sees the label at no move looks again.
  let late =
    ask(409, skill_support.use_request(skills, skill_support.mine, 2, 0))
  assert string.contains(late.1, "label_moved")
  openapi_calls.covered(of, [
    used,
    late,
    ask(
      400,
      openapi_calls.raw(skill_support.call(Put, path, skill_support.mine), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_support.use_request(skills, skills.team, 1, 0)),
    ask(404, skill_support.use_request(skills, skills.foreign, 1, 0)),
    ask(
      413,
      skill_support.call(Put, path, skill_support.mine)
        |> skill_support.with_json([
          #("x", json.string(string.repeat("a", 200_000))),
        ]),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn archive_creation(of: Operation, skills: Skills) -> Nil {
  let context =
    Context(..skills.context, autonomy: autonomy.Full)
    |> support.with_sandboxes
  let name = skills.name
  let conversation = support.fresh("creation")
  let assert #(202, _) = support.message(context, conversation, conversation)
  let #(turn, _) = turns.take(context, conversation)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "skills", support.fresh("k"), [
      #("action", json.string("create")),
      #("name", json.string(name)),
      #("description", json.string("Lists sample invoices.")),
      #("instructions", json.string("Read the sample table.")),
    ])
  turns.finish(context, turn, "Created.")
  let assert Ok(resource) =
    registry.resource_id(
      context.database,
      scopes: [skill_support.mine],
      record: registry.Record(skill_support.mine, registry.Skill, name),
    )
  let path = "/history/archive-creation"
  let archive = fn(name, scope, moves) {
    skill_support.call(Put, "/" <> name <> path, scope)
    |> skill_support.with_json([
      #("version", json.int(1)),
      #("moves", json.int(moves)),
      #("archive_revision", json.int(0)),
      #("resource_id", json.string(int.to_string(resource))),
    ])
  }
  let request = archive(name, skill_support.mine, 1)
  let ask = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  openapi_calls.covered(of, [
    ask(409, archive(name, skill_support.mine, 2)),
    ask(200, request),
    ask(400, openapi_calls.raw(request, "{")),
    ask(401, openapi_calls.without_token(request)),
    ask(403, archive(name, skills.team, 1)),
    ask(404, archive(support.fresh("missing"), skill_support.mine, 1)),
    ask(413, openapi_calls.raw(request, string.repeat(" ", 200_001))),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn retired(of: Operation, skills: Skills) -> Nil {
  agent_support.publish(
    skills.context.database,
    skill_support.mine,
    skills.name,
    1,
    "",
    "Help.",
  )
  let path = "/" <> skills.name <> "/retired"
  let put = fn(name, scope, revision) {
    skill_support.call(Put, "/" <> name <> "/retired", scope)
    |> skill_support.with_json([
      #("retired", json.bool(True)),
      #("revision", json.int(revision)),
    ])
  }
  let request = put(skills.name, skill_support.mine, 0)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let done = ask(200, request)
  openapi_calls.covered(of, [
    done,
    ask(
      400,
      openapi_calls.raw(skill_support.call(Put, path, skill_support.mine), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(403, put(skills.name, skills.team, 0)),
    ask(404, put(support.fresh("none"), skill_support.mine, 0)),
    ask(409, put(skills.name, skill_support.mine, 7)),
    ask(
      413,
      skill_support.call(Put, path, skill_support.mine)
        |> skill_support.with_json([
          #("x", json.string(string.repeat("a", 200_000))),
        ]),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn imports(of: Operation, skills: Skills) -> Nil {
  let request = skill_packages.imports(skill_support.mine)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  openapi_calls.covered(of, [
    ask(200, request),
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_packages.imports("company")),
    ask(404, skill_packages.imports(skills.foreign)),
    ask(422, http_request.set_query(request, [])),
    ..failures(of, skills, request)
  ])
}

fn import_package(of: Operation, skills: Skills) -> Nil {
  let text = skill_packages.instructions(skills.name)
  let archive = skill_packages.zip([skill_packages.item("SKILL.md", text)])
  let request = skill_packages.upload(skill_support.mine, archive)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let commit = "7fd1a60b01f91b314f59955a4e4d4e80d8edf11d"
  let git =
    skill_packages.from_git(
      skill_support.mine,
      "https://github.com/octo/kit",
      commit,
    )
  let unreachable = fn() {
    let sources =
      Sources(
        hosts: skill_source.public_hosts,
        listed: [],
        resolve: fn(_) { [[93, 184, 216, 34]] },
        download: fn(_, _, _) { Error(ffi.DownloadFailed) },
      )
    let context = Context(..skills.context, skill_sources: sources)
    openapi_calls.expect(context, of, 502, git)
  }
  openapi_calls.covered(of, [
    ask(200, request),
    ask(400, openapi_calls.raw(request, "{")),
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_packages.upload("company", archive)),
    ask(404, skill_packages.upload(skills.foreign, archive)),
    ask(
      413,
      skill_packages.upload(skill_support.mine, <<0:size({ 10_100_000 * 8 })>>),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(422, skill_packages.upload(skill_support.mine, <<"text":utf8>>)),
    unreachable(),
    ..failures(of, skills, request)
  ])
}
