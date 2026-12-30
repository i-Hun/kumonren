//// Current sharing and archive state limit the registry labels to search.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import registry
import skill_hub/domain
import skill_hub/postgres as shared
import skill_hub/store
import skill_hub/versions

pub type Selection {
  OwnedOnly
  WithShares
}

pub fn find(
  database: store.Database,
  scopes: List(String),
  label: String,
  selection: Selection,
) -> Result(#(List(domain.Listed), Dict(String, domain.Card)), registry.Refusal) {
  use reach <- result.try(shared.list_shared(database.connection, scopes))
  let shares = case selection {
    OwnedOnly -> []
    WithShares -> reach.shared
  }
  use listed <- result.try(versions.list_label(database, scopes, shares, label))
  let listed =
    list.filter(listed, fn(skill) {
      !list.contains(reach.archived, #(skill.scope, skill.name))
    })
  use cards <- result.map(shared.find_cards(
    database.connection,
    list.map(listed, fn(skill) { skill.sha256 }),
  ))
  #(listed, cards)
}
