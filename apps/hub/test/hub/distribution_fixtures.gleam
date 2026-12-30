//// Pinned in-memory forge responses; production distribution services stay real.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_distribution as distribution
import hub/agent_distribution/identity
import hub/api_session_support
import hub/skill_packages
import hub/skill_source
import hub/support
import pog

pub const now = 1_890_000_000

pub const url = "https://git.example.test/example/kit"

pub const first = "0123456789012345678901234567890123456789"

pub const second = "1123456789012345678901234567890123456789"

pub const third = "2123456789012345678901234567890123456789"

pub fn person(database: pog.Connection) -> String {
  let #(_, _, id) =
    api_session_support.company(
      support.hub(database, None),
      "Distribution owner",
    )
  id
}

pub type Kit {
  Kit(
    skill: String,
    server: String,
    instructions: String,
    skill_text: String,
    prompt: String,
    description: String,
  )
}

pub fn kit() -> Kit {
  Kit(
    skill_packages.fresh(),
    skill_packages.fresh(),
    "Keep synthetic notes.",
    "Use short words.",
    "Summarize notes.",
    "List notes.",
  )
}

fn object(fields: List(#(String, String))) -> json.Json {
  json.object(list.map(fields, fn(field) { #(field.0, json.string(field.1)) }))
}

pub fn manifest(kit: Kit) -> String {
  json.object([
    #("version", json.int(1)),
    #("name", json.string("notes-kit")),
    #("instructions", json.bool(True)),
    #("skills", json.array([kit.skill], json.string)),
    #(
      "schedules",
      json.preprocessed_array([
        object([
          #("name", "weekday-notes"),
          #("prompt", kit.prompt),
          #("cron", "0 9 * * 1-5"),
          #("timezone", "UTC"),
        ]),
      ]),
    ),
    #(
      "mcp",
      json.preprocessed_array([
        json.object([
          #("name", json.string(kit.server)),
          #("description", json.string(kit.description)),
          #("url", json.string("https://mcp.example.test/notes")),
          #(
            "tools",
            json.preprocessed_array([
              object([
                #("name", "recent_notes"),
                #("description", "List titles."),
              ]),
            ]),
          ),
        ]),
      ]),
    ),
  ])
  |> json.to_string
}

pub fn files(kit: Kit) -> List(skill_packages.Item) {
  [
    skill_packages.item("kumonren-agent.json", manifest(kit)),
    skill_packages.item("instructions.md", kit.instructions),
    skill_packages.item(
      "skills/" <> kit.skill <> "/SKILL.md",
      skill_packages.instructions(kit.skill) <> kit.skill_text,
    ),
  ]
}

pub fn digest(files: List(skill_packages.Item)) -> String {
  list.sort(files, fn(a, b) { string.compare(a.name, b.name) })
  |> list.flat_map(fn(item) { [item.name, identity.digest(item.content)] })
  |> identity.hash
}

pub fn source(
  commit: String,
  files: List(skill_packages.Item),
) -> skill_source.Sources {
  let bytes =
    files
    |> list.map(fn(item) {
      skill_packages.Item(..item, name: "kit-" <> commit <> "/" <> item.name)
    })
    |> skill_packages.tar_gz
  skill_source.Sources(
    hosts: [#("git.example.test", skill_source.GitHub)],
    listed: [],
    resolve: fn(host) {
      assert host == "git.example.test"
      [[93, 184, 216, 34]]
    },
    download: fn(path, host, _) {
      assert path
        == "https://93.184.216.34/example/kit/archive/" <> commit <> ".tar.gz"
      assert host == "git.example.test"
      Ok(#(200, bytes))
    },
  )
}

pub fn preview(
  database: pog.Connection,
  owner: String,
  commit: String,
  kit: Kit,
) -> String {
  preview_report(database, owner, commit, kit) |> approval
}

pub fn preview_report(
  database: pog.Connection,
  owner: String,
  commit: String,
  kit: Kit,
) -> String {
  let artifacts = files(kit)
  let assert Ok(report) =
    distribution.run(
      database,
      source(commit, artifacts),
      distribution.Preview(owner, url, commit, digest(artifacts)),
      now,
    )
  assert !string.contains(report, kit.instructions)
  assert !string.contains(report, kit.prompt)
  assert !string.contains(report, "https://mcp.example.test/notes")
  report
}

pub fn approval(report: String) -> String {
  let assert Ok(#(_, approval)) = string.split_once(report, "approval: ")
  string.trim(approval)
}

pub fn reviewed_server(report: String, server: String) -> String {
  let assert Ok(line) =
    report
    |> string.split("\n")
    |> list.find(fn(line) {
      string.contains(line, " mcp/" <> server <> " sha256:")
    })
  let assert Ok(#(_, field)) = string.split_once(line, " definition sha256: ")
  let assert Ok(sha256) = field |> string.split(" ") |> list.first
  sha256
}

pub fn apply(
  database: pog.Connection,
  owner: String,
  commit: String,
  kit: Kit,
  approval: String,
) -> Result(String, distribution.Refusal) {
  distribution.run(
    database,
    source(commit, files(kit)),
    distribution.Apply(owner, url, commit, Some(approval)),
    now,
  )
}
