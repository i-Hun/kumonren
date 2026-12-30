import agent_distribution as ledger
import audit
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/agent_distribution as distribution
import hub/distribution_fixtures.{Kit} as fixture
import hub/distribution_preservation
import hub/erase
import hub/skill_packages
import hub/skill_source
import hub/support
import instructions
import mcp_hub
import pog
import registry
import sessions
import triggers

fn history(
  database: pog.Connection,
  owner: String,
  kind: registry.Kind,
  name: String,
) -> Result(registry.History, registry.Refusal) {
  let scope = "personal/" <> owner
  registry.read_history(
    registry.postgres(database),
    scopes: [scope],
    record: registry.Record(scope, kind, name),
  )
}

pub fn preview_does_not_write_and_approval_is_only_for_its_owner_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let another = fixture.person(database)
  let kit = fixture.kit()
  let approval = fixture.preview(database, owner, fixture.first, kit)
  assert ledger.find(database, owner) == Ok(None)
  assert instructions.recent(database, person: owner) == Ok([])
  assert triggers.of_person(database, owner) == Ok([])
  assert history(database, owner, registry.Skill, kit.skill)
    == Error(registry.NotFound)
  assert history(database, owner, registry.McpServer, kit.server)
    == Error(registry.NotFound)
  assert fixture.apply(database, another, fixture.first, kit, approval)
    == Error(distribution.ApprovalChanged)
  assert ledger.find(database, another) == Ok(None)
  assert instructions.recent(database, person: another) == Ok([])
  assert result.is_ok(fixture.apply(
    database,
    owner,
    fixture.first,
    kit,
    approval,
  ))
}

pub fn updates_keep_resource_identity_and_only_disable_changed_automation_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let preserved = distribution_preservation.seed(database, owner)
  let kit = fixture.kit()
  let report = fixture.preview_report(database, owner, fixture.first, kit)
  let approval = fixture.approval(report)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  preserved()
  let assert Ok([paused]) = triggers.of_person(database, owner)
  assert paused.paused
  let scope = "personal/" <> owner
  let catalog = mcp_hub.catalog(database)
  let enable = fn(preview) {
    mcp_hub.distribution.enable(
      database,
      scope,
      kit.server,
      owner,
      fixture.reviewed_server(preview, kit.server),
    )
  }
  assert enable(report) == Ok(Nil)
  let assert Ok(Nil) =
    triggers.resume_definition(
      database,
      owner,
      paused.id,
      paused.definition_version,
      fixture.now,
    )
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  let assert Ok([running]) = triggers.of_person(database, owner)
  assert !running.paused
  let assert Ok([initial]) = instructions.recent(database, person: owner)
  assert #(initial.number, initial.text) == #(1, kit.instructions)
  let changed =
    Kit(
      ..kit,
      instructions: "Record open questions.",
      skill_text: "Use headings.",
    )
  let changed = Kit(..changed, prompt: "Summarize decisions.")
  let approved = fixture.preview(database, owner, fixture.second, changed)
  let obsolete = fixture.preview(database, owner, fixture.third, changed)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.second, changed, approved)
  preserved()
  let assert Ok([latest, retained]) =
    instructions.recent(database, person: owner)
  assert retained == initial
  assert #(latest.number, latest.text) == #(2, changed.instructions)
  assert fixture.apply(database, owner, fixture.third, changed, obsolete)
    == Error(distribution.ApprovalChanged)
  let assert Ok([updated]) = triggers.of_person(database, owner)
  assert updated.id == paused.id
  assert updated.paused
  assert updated.prompt == changed.prompt
  let assert Ok(skills) = history(database, owner, registry.Skill, kit.skill)
  assert list.map(skills.versions, fn(v) { v.number }) == [1, 2]
  assert skills.moves == []
  let assert Ok(servers) =
    history(database, owner, registry.McpServer, kit.server)
  assert list.length(servers.versions) == 1
  let assert Ok(in_use) = mcp_hub.routes(catalog, fn(_) { Nil })
  assert list.any(in_use, fn(route) { route.0 == kit.server })

  let assert Ok(Nil) =
    triggers.resume_definition(
      database,
      owner,
      updated.id,
      updated.definition_version,
      fixture.now,
    )
  let changed = Kit(..changed, description: "Review recent notes.")
  let updated_report =
    fixture.preview_report(database, owner, fixture.third, changed)
  let assert Ok(_) =
    fixture.apply(
      database,
      owner,
      fixture.third,
      changed,
      fixture.approval(updated_report),
    )
  let assert Ok([still_running]) = triggers.of_person(database, owner)
  assert !still_running.paused
  let assert Ok(in_use) = mcp_hub.routes(catalog, fn(_) { Nil })
  assert !list.any(in_use, fn(route) { route.0 == kit.server })
  assert result.is_error(enable(report))
  assert enable(updated_report) == Ok(Nil)
  let assert Ok(in_use) = mcp_hub.routes(catalog, fn(_) { Nil })
  assert list.any(in_use, fn(route) { route.0 == kit.server })
  let assert Ok(still_two) = history(database, owner, registry.Skill, kit.skill)
  assert still_two == skills
}

pub fn local_instructions_cannot_be_replaced_on_install_or_after_review_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let another = fixture.person(database)
  let kit = fixture.kit()
  let assert Ok(Nil) =
    instructions.write(
      database,
      person: another,
      text: "Personal text",
      seen: 0,
    )
  assert result.is_error(distribution.run(
    database,
    fixture.source(fixture.first, fixture.files(kit)),
    distribution.Preview(
      another,
      fixture.url,
      fixture.first,
      fixture.digest(fixture.files(kit)),
    ),
    fixture.now,
  ))
  let approval = fixture.preview(database, owner, fixture.first, kit)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  let changed =
    Kit(
      ..kit,
      instructions: "Use a weekly summary.",
      prompt: "Review the week.",
    )
  let approved = fixture.preview(database, owner, fixture.second, changed)
  let assert Ok(Nil) =
    instructions.write(database, person: owner, text: "My local text", seen: 1)
  assert result.is_error(fixture.apply(
    database,
    owner,
    fixture.second,
    changed,
    approved,
  ))
  let assert Ok([instructions.Version(2, "My local text", _), _]) =
    instructions.recent(database, person: owner)
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  assert schedule.prompt == kit.prompt
  let assert Ok(Some(state)) = ledger.find(database, owner)
  assert state.revision == 1
}

pub fn mutable_refs_extra_fields_and_undeclared_files_cannot_be_reviewed_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let review = fn(commit, artifacts) {
    distribution.run(
      database,
      fixture.source(fixture.first, artifacts),
      distribution.Preview(
        owner,
        fixture.url,
        commit,
        fixture.digest(artifacts),
      ),
      fixture.now,
    )
  }
  assert review("main", fixture.files(kit))
    == Error(distribution.Fetch(skill_source.CommitRequired))
  let assert [manifest_file, ..assets] = fixture.files(kit)
  let add_field = fn(field) {
    let text =
      fixture.manifest(kit)
      |> string.replace("{\"version\":1,", "{" <> field <> ",\"version\":1,")
    [skill_packages.item(manifest_file.name, text), ..assets]
  }
  assert result.is_error(review(fixture.first, add_field("\"enabled\":true")))
  assert result.is_error(review(fixture.first, add_field("\"version\":1")))
  assert result.is_error(
    review(fixture.first, [
      skill_packages.item("scripts/run.sh", "not run"),
      ..fixture.files(kit)
    ]),
  )
  assert result.is_error(
    review(fixture.first, [
      skill_packages.Item(..manifest_file, link: True),
      ..assets
    ]),
  )
  assert ledger.find(database, owner) == Ok(None)
  assert triggers.of_person(database, owner) == Ok([])
}

pub fn removing_a_managed_schedule_is_refused_without_stopping_it_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let approval = fixture.preview(database, owner, fixture.first, kit)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  let assert Ok(Nil) =
    triggers.resume_definition(
      database,
      owner,
      schedule.id,
      schedule.definition_version,
      fixture.now,
    )
  let assert [manifest_file, ..assets] = fixture.files(kit)
  let assert Ok(#(before, tail)) =
    string.split_once(fixture.manifest(kit), "\"schedules\":[")
  let assert Ok(#(_, after)) = string.split_once(tail, "],\"mcp\":")
  let removed = before <> "\"schedules\":[],\"mcp\":" <> after
  let artifacts = [skill_packages.item(manifest_file.name, removed), ..assets]
  let source = fixture.source(fixture.second, artifacts)
  assert distribution.run(
      database,
      source,
      distribution.Preview(
        owner,
        fixture.url,
        fixture.second,
        fixture.digest(artifacts),
      ),
      fixture.now,
    )
    == Error(distribution.Removal("schedule", "weekday-notes"))
  let assert Ok([still_running]) = triggers.of_person(database, owner)
  assert !still_running.paused
  assert still_running.id == schedule.id
}

pub fn the_old_approval_cannot_reinstall_erased_content_test() -> Nil {
  use database <- support.with_database
  let owner = fixture.person(database)
  let kit = fixture.kit()
  let approval = fixture.preview(database, owner, fixture.first, kit)
  let assert Ok(_) =
    fixture.apply(database, owner, fixture.first, kit, approval)
  let assert Ok(0) =
    erase.person(
      database,
      sessions.postgres_turns(database),
      owner,
      by: audit.Installation,
    )
  assert ledger.find(database, owner) == Ok(None)
  assert instructions.recent(database, person: owner) == Ok([])
  assert triggers.of_person(database, owner) == Ok([])
  assert history(database, owner, registry.Skill, kit.skill)
    == Error(registry.NotFound)
  assert fixture.apply(database, owner, fixture.first, kit, approval)
    == Error(distribution.ApprovalChanged)
}
