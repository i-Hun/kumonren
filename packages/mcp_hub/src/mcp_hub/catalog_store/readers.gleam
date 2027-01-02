//// PostgreSQL readers of enabled routes and all servers of a scope.

import gleam/list
import gleam/result
import mcp_hub/catalog.{type Entry, Entry}
import mcp_hub/catalog_store/postgres
import mcp_hub/catalog_store/sql
import mcp_hub/catalog_store/texts
import mcp_hub/ports
import mcp_hub/store
import pog

pub const switch_all_off = postgres.switch_all_off

pub const hold = postgres.hold

/// A publication and its label are stored together or not at all.
pub fn catalog(database: pog.Connection) -> ports.Catalog {
  ports.Catalog(
    database:,
    entries: fn() { entries(database) },
    body: texts.current(database, _),
    bodies: texts.current_many(database, _),
    all: all(database, _),
    offers: fn(_, _) { True },
    modes: fn() { Ok(fn(_, mode) { mode }) },
  )
}

fn entries(database: pog.Connection) -> Result(List(Entry), ports.StoreError) {
  use returned <- result.map(store.query(sql.list_servers(database)))
  use row <- list.map(returned.rows)
  Entry(name: row.name, scope: row.scope, audience: audience(row.teams))
}

fn all(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(#(Entry, catalog.Switch)), ports.StoreError) {
  use returned <- result.map(
    store.query(sql.list_scope_servers(database, scopes)),
  )
  use row <- list.map(returned.rows)
  let entry =
    Entry(name: row.name, scope: row.scope, audience: audience(row.teams))
  let switch = case row.enabled {
    True -> catalog.On
    False -> catalog.Off
  }
  #(entry, switch)
}

/// The table holds no empty list of teams.
fn audience(teams: List(String)) -> catalog.Audience {
  case teams {
    [] -> catalog.Everybody
    _ -> catalog.Teams(teams)
  }
}
