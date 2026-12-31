import agent_distribution as ledger
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/agent_distribution
import hub/distribution_fixtures as fixture
import hub/skill_packages
import hub/support
import pog
import storage
import triggers

pub fn a_new_revision_cannot_keep_an_independently_removed_schedule_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let original = fixture.preview(database, owner, fixture.first, kit)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, original)
  let changed = fixture.Kit(..kit, instructions: "Record decisions.")
  let approved = fixture.preview(database, owner, fixture.second, changed)
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  assert triggers.remove(database, owner, schedule.id) == Ok(True)
  let before = ledger.find(database, owner)
  let refused = review(database, owner, fixture.second, fixture.files(changed))
  let assert Error(agent_distribution.Resource("schedule", "weekday-notes", _)) =
    refused
  let assert Error(agent_distribution.Resource("schedule", "weekday-notes", _)) =
    fixture.apply(database, owner, fixture.second, changed, approved)
  assert ledger.find(database, owner) == before
  assert triggers.of_person(database, owner) == Ok([])
}

pub fn new_schedules_share_one_quota_in_preview_and_apply_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let assert [manifest, ..rest] = fixture.files(kit)
  let text =
    string.replace(
      fixture.manifest(kit),
      "],\"mcp\":",
      ",{\"name\":\"month-end\",\"prompt\":\"Prepare notes.\",\"cron\":\"0 9 1 * *\",\"timezone\":\"UTC\"}],\"mcp\":",
    )
  let files = [skill_packages.item(manifest.name, text), ..rest]
  let source = fixture.source(fixture.first, files)
  fill(
    database,
    owner,
    list.repeat(Nil, triggers.per_person - 2)
      |> list.index_map(fn(_, index) { index }),
  )
  let assert Ok(report) = review(database, owner, fixture.first, files)
  let assert Ok(#(_, approved)) = string.split_once(report, "approval: ")
  fill(database, owner, [triggers.per_person - 1])
  let before = triggers.of_person(database, owner)
  let assert Error(agent_distribution.Resource("schedule", "quota", _)) =
    review(database, owner, fixture.first, files)
  let assert Error(agent_distribution.Resource("schedule", "quota", _)) =
    agent_distribution.run(
      database,
      source,
      agent_distribution.Apply(
        owner,
        fixture.url,
        fixture.first,
        Some(string.trim(approved)),
      ),
      fixture.now,
    )
  assert triggers.of_person(database, owner) == before
  assert ledger.find(database, owner) == Ok(None)
}

pub fn preview_announces_newly_disabled_automation_without_configuration_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let approval = fixture.preview(database, owner, fixture.first, kit)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  let changed =
    fixture.Kit(
      ..kit,
      prompt: "Sensitive sample prompt.",
      description: "Sensitive sample description.",
    )
  let assert Ok(report) =
    review(database, owner, fixture.second, fixture.files(changed))
  assert string.contains(report, "will pause")
  assert string.contains(report, "will be staged off")
  assert !string.contains(report, changed.prompt)
  assert !string.contains(report, changed.description)
  assert !string.contains(report, "https://mcp.example.test/notes")
}

fn review(
  database: pog.Connection,
  owner: String,
  commit: String,
  files: List(skill_packages.Item),
) -> Result(String, agent_distribution.Refusal) {
  agent_distribution.run(
    database,
    fixture.source(commit, files),
    agent_distribution.Preview(
      owner,
      fixture.url,
      commit,
      fixture.digest(files),
    ),
    fixture.now,
  )
}

fn fill(database: pog.Connection, owner: String, names: List(Int)) -> Nil {
  let assert Ok(Nil) =
    storage.long_transaction(
      database,
      fn(_) { "schedule storage unavailable" },
      fn(tx) {
        list.try_each(names, fn(number) {
          let draft =
            triggers.draft(
              None,
              "Ordinary " <> int.to_string(number),
              "Ordinary work.",
              None,
              triggers.once(fixture.now + 300),
              None,
              triggers.kept,
            )
          triggers.create(tx, owner, draft, now: fixture.now)
          |> result.replace(Nil)
          |> result.replace_error("could not fill quota")
        })
      },
    )
  Nil
}
