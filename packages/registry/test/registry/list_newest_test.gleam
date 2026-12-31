//// Input checks for listing the newest versions.

import registry
import registry/database

pub fn an_invalid_scope_never_reaches_the_store_test() -> Nil {
  assert registry.list_newest(
      database.unstarted_store(),
      scopes: ["a b"],
      kind: registry.Skill,
    )
    == Error(registry.Invalid("scopes"))
}
