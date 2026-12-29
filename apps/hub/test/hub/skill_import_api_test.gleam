//// An import through the API: drafts with their origin, and nothing more.

import gleam/bit_array
import gleam/crypto
import gleam/http.{Get}
import gleam/list
import gleam/string
import hub/context.{Context}
import hub/openapi
import hub/skill_packages
import hub/skill_source.{Sources}
import hub/skill_support.{type Skills, Skills}
import hub/support

const commit = "7fd1a60b01f91b314f59955a4e4d4e80d8edf11d"

fn servers() -> String {
  "{\"mcpServers\":{\"docs\":{\"url\":\"https://mcp.example.com/mcp\"},"
  <> "\"run\":{\"command\":\"sh\"}}}"
}

fn plugin(name: String) -> List(skill_packages.Item) {
  [
    skill_packages.item(".claude-plugin/plugin.json", "{}"),
    skill_packages.item(".mcp.json", servers()),
    skill_packages.item("hooks/hooks.json", "{}"),
    skill_packages.item(
      "skills/" <> name <> "/SKILL.md",
      skill_packages.instructions(name),
    ),
    skill_packages.item("skills/" <> name <> "/scripts/run.sh", "echo"),
  ]
}

fn sha256(bytes: BitArray) -> String {
  crypto.hash(crypto.Sha256, bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn text(body: String, path: List(String)) -> String {
  let assert openapi.Text(found) = openapi.at(openapi.parse(body), path)
  found
}

fn read(skills: Skills, path: String) -> #(Int, String) {
  skill_support.send(skills, skill_support.call(Get, path, skill_support.mine))
}

pub fn an_upload_makes_a_draft_and_says_what_was_left_out_test() -> Nil {
  use skills <- skill_support.with_skills
  let name = skills.name
  let archive = skill_packages.zip(plugin(name))
  let request = skill_packages.upload(skill_support.mine, archive)
  let assert #(200, body) = skill_support.send(skills, request)
  assert text(body, ["source", "kind"]) == "archive"
  assert text(body, ["source", "package_sha256"]) == sha256(archive)
  list.each(
    [
      "{\"path\":\"skills/"
        <> name
        <> "/scripts/run.sh\",\"reason\":\"script\"}",
      "{\"path\":\"hooks/hooks.json\",\"reason\":\"hook\"}",
      "{\"path\":\".mcp.json: run\",\"reason\":\"local_server\"}",
      "\"mcp_servers\":[{\"name\":\"docs\",\"url\":\"https://mcp.example.com/mcp\"",
      "\"name\":\"" <> name <> "\",\"version\":1",
    ],
    fn(part) {
      assert string.contains(body, part)
    },
  )
  // Nothing is in use, and the version says where it came from.
  let assert #(404, _) = read(skills, "/" <> name)
  let assert #(200, version) = read(skills, "/" <> name <> "/versions/1")
  assert text(version, ["imported_from", "package_sha256"]) == sha256(archive)
  assert string.contains(version, "\"findings\":[]")
  assert !string.contains(version, "run.sh")
  let assert #(200, listed) =
    skill_support.send(skills, skill_packages.imports(skill_support.mine))
  assert string.contains(listed, "https://mcp.example.com/mcp")
  // The usual steps publish it.
  let draft = text(version, ["sha256"])
  use step <- list.each(["submit", "publish"])
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.step_request(skills, skill_support.mine, "1", step, draft),
    )
}

pub fn a_draft_of_somebody_is_not_overwritten_test() -> Nil {
  use skills <- skill_support.with_skills
  let kept = skill_support.draft(skills, skill_support.mine, "1", "My words.")
  let archive = skill_packages.zip(plugin(skills.name))
  let request = skill_packages.upload(skill_support.mine, archive)
  let assert #(200, body) = skill_support.send(skills, request)
  assert string.contains(body, "\"skills\":[]")
  assert string.contains(body, "\"reason\":\"draft_exists\"")
  let assert #(200, version) = read(skills, "/" <> skills.name <> "/versions/1")
  assert text(version, ["sha256"]) == kept
  assert string.contains(version, "\"imported_from\":null")
}

pub fn an_import_after_a_published_version_makes_the_next_test() -> Nil {
  use skills <- skill_support.with_skills
  skill_support.published(skills, skill_support.mine, "1", "My words.")
  let archive = skill_packages.tar_gz(plugin(skills.name))
  let request = skill_packages.upload(skill_support.mine, archive)
  let assert #(200, body) = skill_support.send(skills, request)
  assert string.contains(body, "\"version\":2")
}

/// A hub whose repository holds `archive` and whose names have `address`.
fn with_repository(
  skills: Skills,
  archive: BitArray,
  address: List(Int),
) -> Skills {
  let sources =
    Sources(
      hosts: skill_source.public_hosts,
      listed: [],
      resolve: fn(_) { [address] },
      download: fn(_, _, _) { Ok(#(200, archive)) },
    )
  Skills(..skills, context: Context(..skills.context, skill_sources: sources))
}

pub fn a_commit_of_a_repository_keeps_its_address_test() -> Nil {
  use skills <- skill_support.with_skills
  // A forge puts everything into one directory.
  let archive =
    plugin(skills.name)
    |> list.map(fn(one) {
      skill_packages.Item(..one, name: "kit-" <> commit <> "/" <> one.name)
    })
    |> skill_packages.tar_gz
  let skills = with_repository(skills, archive, [93, 184, 216, 34])
  let request =
    skill_packages.from_git(
      skill_support.mine,
      "https://github.com/octo/kit",
      commit,
    )
  let assert #(200, body) = skill_support.send(skills, request)
  assert text(body, ["source", "commit"]) == commit
  assert text(body, ["source", "url"]) == "https://github.com/octo/kit"
  assert string.contains(body, "{\"path\":\"hooks/hooks.json\"")
  let assert #(200, version) = read(skills, "/" <> skills.name <> "/versions/1")
  assert text(version, ["imported_from", "commit"]) == commit
}

pub fn a_private_address_and_a_path_escape_store_nothing_test() -> Nil {
  use skills <- skill_support.with_skills
  let escaping =
    skill_packages.zip([
      skill_packages.item("../x.md", "x"),
      ..plugin(skills.name)
    ])
  let internal = with_repository(skills, escaping, [10, 0, 0, 1])
  let from_git =
    skill_packages.from_git(
      skill_support.mine,
      "https://github.com/octo/kit",
      commit,
    )
  assert skill_support.send(internal, from_git)
    == #(422, "{\"error\":\"private_address\"}")
  let upload = skill_packages.upload(skill_support.mine, escaping)
  let assert #(422, body) = skill_support.send(skills, upload)
  assert text(body, ["error"]) == "path_escape"
  let assert #(404, _) = read(skills, "/" <> skills.name <> "/versions/1")
  Nil
}

pub fn nothing_is_fetched_for_who_may_not_write_test() -> Nil {
  use skills <- skill_support.with_skills
  let sources =
    Sources(
      hosts: skill_source.public_hosts,
      listed: [],
      resolve: fn(_) { panic as "resolved for a stranger" },
      download: fn(_, _, _) { panic as "fetched for a stranger" },
    )
  let context = Context(..skills.context, skill_sources: sources)
  use scope <- list.each([skills.foreign, "company"])
  let request =
    skill_packages.from_git(scope, "https://github.com/octo/kit", commit)
  let #(status, _) = support.send(context, request)
  assert status == 403 || status == 404
  let #(status, _) = support.send(context, skill_packages.imports(scope))
  assert status == 403 || status == 404
}
