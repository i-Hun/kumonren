//// PostgreSQL adapter of the objects without a record. `sql.gleam` is generated
//// by squirrel.

import gleam/list
import gleam/result
import objects/list_dropped/sql
import objects/ports.{type Failure}
import objects/store
import pog

pub fn names(database: pog.Connection) -> Result(List(String), Failure) {
  use found <- result.map(store.query(sql.list_dropped(database)))
  use row <- list.map(found.rows)
  row.name
}
