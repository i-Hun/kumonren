//// The import slice against a fake store: it only hands the package on.

import skill_hub/domain
import skill_hub/fake
import skill_hub/import_package/handler
import skill_hub/outside
import skill_hub/ports

fn command(id: String) -> ports.NewImport {
  ports.NewImport(
    id:,
    scope: "personal/p",
    source: outside.Source(outside.Archive, "", "", "", "digest"),
    package: outside.Package([], [], []),
    person: "p",
  )
}

pub fn an_import_without_an_id_is_refused_test() -> Nil {
  assert handler.handle(fake.unreachable(), command(""))
    == Error(domain.Invalid(field: "id"))
}

pub fn the_refusal_of_the_store_comes_back_test() -> Nil {
  assert handler.handle(fake.unreachable(), command("one"))
    == Error(domain.Refused(fake.unused))
}
