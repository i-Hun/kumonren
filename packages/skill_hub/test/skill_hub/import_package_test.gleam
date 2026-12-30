//// An import stores its origin and drafts together, but publishes nothing.

import gleam/bit_array
import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/database
import skill_hub/domain
import skill_hub/fake

pub fn an_import_without_an_id_is_refused_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  assert skill_hub.import_package(
      store,
      id: "",
      scope:,
      source: source(),
      package: package(),
      person: "ann",
    )
    == Error(skill_hub.Refused(registry.Invalid("id")))
  assert skill_hub.list_imports(store, scopes: [scope]) == Ok([])
}

pub fn the_import_records_the_version_and_its_origin_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let source = source()
  let add = fn() {
    skill_hub.import_package(
      store,
      id: scope,
      scope:,
      source:,
      package: package(),
      person: "ann",
    )
  }
  let assert Ok(imported) = add()
  let assert [draft] = imported.skills
  assert #(draft.name, draft.version) == #("month-report", 1)
  assert skill_hub.list_imports(store, scopes: [scope]) == Ok([imported])
  assert skill_hub.origin(store, scope:, name: draft.name, version: 1)
    == Ok(Some(#(source, draft.sha256)))
  assert skill_hub.origin(store, scope:, name: draft.name, version: 2)
    == Ok(None)
  let found = database.inspect(store, scope, 1)
  assert #(found.sha256, found.files)
    == #(draft.sha256, [skill_hub.File("SKILL.md", fake.instructions)])
  assert database.read(store, [scope], scope)
    == Error(skill_hub.Refused(registry.NotFound))
  let assert Error(skill_hub.Refused(registry.Failed(_))) = add()
  assert skill_hub.list_imports(store, scopes: [scope]) == Ok([imported])
}

fn source() -> skill_hub.Source {
  skill_hub.archive_source(path: "", sha256: domain.digest(fake.instructions))
}

fn package() -> skill_hub.Package {
  let assert Ok(package) =
    skill_hub.read_package(
      [
        skill_hub.file_entry(
          "SKILL.md",
          bit_array.from_string(fake.instructions),
        ),
      ],
      under: "",
    )
  package
}
