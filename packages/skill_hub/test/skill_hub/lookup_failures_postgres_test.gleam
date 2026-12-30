//// PostgreSQL lookup failures are permanent refusals, not missing results.

import pog
import registry
import skill_hub
import skill_hub/database
import skill_hub/database/sql

pub fn a_sharing_query_defect_is_reported_to_search_and_read_test() -> Nil {
  use database <- database.with_db
  let owner = database.fresh()
  let reader = database.fresh()
  database.in_use(database, owner)
  let assert Ok(registry.Done) =
    skill_hub.change_access(
      skill_hub.postgres(database),
      scopes: [owner],
      scope: owner,
      name: "month-report",
      with: reader,
      grant: skill_hub.given,
      seen: 0,
      person: "ann",
    )
  let failed = registry.Failed(detail: "42P01 undefined_table")
  assert rolled_back(database, fn(tx) {
      let assert Ok(_) = sql.hide_access(tx)
      find(skill_hub.postgres(tx), reader)
    })
    == Error(skill_hub.Refused(failed))
  assert rolled_back(database, fn(tx) {
      let assert Ok(_) = sql.hide_access(tx)
      database.read(skill_hub.postgres(tx), [reader], owner)
    })
    == Error(skill_hub.Refused(failed))
}

pub fn a_card_query_defect_is_reported_to_search_and_read_test() -> Nil {
  use database <- database.with_db
  let scope = database.fresh()
  database.in_use(database, scope)
  let failed = registry.Failed(detail: "42703 undefined_column")
  assert rolled_back(database, fn(tx) {
      let assert Ok(_) = sql.hide_card_description(tx)
      find(skill_hub.postgres(tx), scope)
    })
    == Error(skill_hub.Refused(failed))
  assert rolled_back(database, fn(tx) {
      let assert Ok(_) = sql.hide_card_description(tx)
      database.read(skill_hub.postgres(tx), [scope], scope)
    })
    == Error(skill_hub.Refused(failed))
}

pub fn a_registry_read_defect_is_not_a_missing_skill_test() -> Nil {
  use database <- database.with_db
  let scope = database.fresh()
  database.in_use(database, scope)
  assert rolled_back(database, fn(tx) {
      let assert Ok(_) = sql.hide_card_description(tx)
      // An error deliberately leaves the transaction unable to read the label.
      let assert Error(pog.PostgresqlError(code: "42703", ..)) =
        sql.hide_card_description(tx)
      database.read(skill_hub.postgres(tx), [scope], scope)
    })
    == Error(
      skill_hub.Refused(registry.Failed(
        detail: "25P02 in_failed_sql_transaction",
      )),
    )
}

fn rolled_back(database: pog.Connection, run: fn(pog.Connection) -> a) -> a {
  let assert Error(pog.TransactionRolledBack(answer)) =
    pog.transaction(database, fn(tx) { Error(run(tx)) })
  answer
}

fn find(
  store: skill_hub.Store,
  scope: String,
) -> Result(List(skill_hub.Found), skill_hub.Refusal) {
  skill_hub.find_skills(store, scopes: [scope], label: "production", words: "")
}
