import gleam/bit_array
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_distribution/skills
import hub/skill_support
import hub/support
import people
import registry
import skill_hub
import storage

pub fn update_archives_the_untouched_draft_and_stages_a_new_one_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let scope = skill_support.mine
  let name = support.fresh("skill")
  let first = package(name, "First.")
  let second = package(name, "Second.")
  let first_source = source(name, "0")
  let second_source = source(name, "1")
  let assert Ok(first_locator) =
    skills.stage(database, person, name, None, first, first_source)
  let assert Ok(Ok(Nil)) =
    storage.snapshot(database, fn(snapshot) {
      skills.check(snapshot, person, name, Some(first_locator))
    })
  let assert Ok(second_locator) =
    skills.stage(
      database,
      person,
      name,
      Some(first_locator),
      second,
      second_source,
    )
  assert first_locator != second_locator

  let record = registry.Record(scope, registry.Skill, name)
  let registry_store = registry.postgres(database)
  let assert Ok(history) =
    registry.read_history(registry_store, scopes: [scope], record:)
  assert list.map(history.versions, fn(version) {
      #(version.number, version.state)
    })
    == [
      #(1, registry.Rejected),
      #(2, registry.Draft),
    ]
  assert history.moves == []
  let store = skill_hub.postgres(database)
  let assert Ok(previous) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  assert previous.files == files(name, "First.")
  assert skill_hub.origin(store, scope:, name:, version: 1)
    == Ok(Some(#(first_source, previous.sha256)))
  let assert Ok(current) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 2)
  assert current.files == files(name, "Second.")
  assert skill_hub.origin(store, scope:, name:, version: 2)
    == Ok(Some(#(second_source, current.sha256)))
}

pub fn local_edit_of_the_managed_draft_refuses_the_update_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let scope = skill_support.mine
  let name = support.fresh("skill")
  let assert Ok(locator) =
    skills.stage(
      database,
      person,
      name,
      None,
      package(name, "First."),
      source(name, "0"),
    )
  let store = skill_hub.postgres(database)
  let assert Ok(first) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  let local = files(name, "Locally edited.")
  let assert Ok(registry.Done) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files: local,
      seen: Some(first.sha256),
      person:,
    )
  assert skills.check(database, person, name, Some(locator))
    == Error(skills.Conflict)
  assert skills.stage(
      database,
      person,
      name,
      Some(locator),
      package(name, "Second."),
      source(name, "1"),
    )
    == Error(skills.Conflict)
  let assert Ok(retained) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  assert retained.files == local
  let assert Ok(history) =
    registry.read_history(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
    )
  let assert [retained] = history.versions
  assert retained.state == registry.Draft
}

pub fn a_local_skill_is_not_adopted_even_with_identical_text_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let scope = skill_support.mine
  let name = support.fresh("skill")
  let store = skill_hub.postgres(database)
  let assert Ok(registry.Done) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files: files(name, "Local."),
      seen: None,
      person:,
    )
  assert skills.check(database, person, name, None) == Error(skills.Conflict)
  assert skills.stage(
      database,
      person,
      name,
      None,
      package(name, "Local."),
      source(name, "1"),
    )
    == Error(skills.Conflict)
  assert skill_hub.origin(store, scope:, name:, version: 1) == Ok(None)
}

pub fn updating_a_published_import_does_not_change_the_skill_in_use_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let scope = skill_support.mine
  let name = support.fresh("skill")
  let assert Ok(locator) =
    skills.stage(
      database,
      person,
      name,
      None,
      package(name, "First."),
      source(name, "0"),
    )
  let store = skill_hub.postgres(database)
  let assert Ok(first) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  list.each([registry.Submit, registry.Publish], fn(step) {
    let assert Ok(registry.Done) =
      skill_hub.change_state(
        store,
        scopes: [scope],
        scope:,
        name:,
        version: 1,
        sha256: first.sha256,
        step:,
        person:,
      )
  })
  let assert Ok(registry.Done) =
    registry.move_label(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version: 1,
      seen: 0,
      person:,
    )
  let assert Ok(_) =
    skills.stage(
      database,
      person,
      name,
      Some(locator),
      package(name, "Second."),
      source(name, "1"),
    )
  let assert Ok(active) =
    skill_hub.read_skill(
      store,
      scopes: [scope],
      scope:,
      name:,
      label: "production",
    )
  assert active.version == 1
  assert active.files == files(name, "First.")
}

pub fn prepare_refuses_extra_files_and_runtime_front_matter_test() -> Nil {
  let name = "one"
  let path = "skills/one/SKILL.md"
  let entry =
    skill_hub.file_entry(
      path,
      bit_array.from_string(skill_support.instructions(name, "Run nothing.")),
    )
  let extra = skill_hub.file_entry("skills/one/.mcp.json", <<"{}":utf8>>)
  assert skills.prepare(name, [entry, extra]) == Error(skills.InvalidSkill)
  let config =
    skill_hub.file_entry(path, <<
      "---\nname: one\ndescription: Checks invoices.\nconfig: {}\n---\nInstructions.\n":utf8,
    >>)
  assert skills.prepare(name, [config]) == Error(skills.InvalidSkill)
  let mismatched =
    skill_hub.file_entry(
      path,
      bit_array.from_string(skill_support.instructions("two", "Run nothing.")),
    )
  assert skills.prepare(name, [mismatched]) == Error(skills.InvalidSkill)
}

fn files(name: String, body: String) -> List(skill_hub.File) {
  [skill_hub.File("SKILL.md", skill_support.instructions(name, body))]
}

fn package(name: String, body: String) -> skill_hub.Package {
  let assert Ok(package) =
    skills.prepare(name, [
      skill_hub.file_entry(
        "skills/" <> name <> "/SKILL.md",
        bit_array.from_string(skill_support.instructions(name, body)),
      ),
    ])
  package
}

fn source(name: String, digit: String) -> skill_hub.Source {
  skill_hub.git_source(
    url: "https://example.test/distribution",
    commit: string.repeat(digit, 40),
    path: "skills/" <> name,
    sha256: string.repeat(digit, 64),
  )
}
