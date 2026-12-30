//// Slice: published skills in the given scopes, optionally including shares.

import gleam/dict
import gleam/list
import gleam/result
import gleam/string
import skill_hub/domain
import skill_hub/find_skills/postgres
import skill_hub/store

/// Every word of `words` has to match; without words all skills do.
pub type Command {
  Command(
    scopes: List(String),
    label: String,
    words: String,
    selection: postgres.Selection,
  )
}

/// A version that was published past the check has no card and is left out,
/// because nobody can use it.
pub fn handle(
  database: store.Database,
  command: Command,
) -> Result(List(#(domain.Listed, domain.Card)), store.Refusal) {
  let Command(scopes:, label:, words:, selection:) = command
  use #(listed, cards) <- result.map(
    postgres.find(database, scopes, label, selection)
    |> result.map_error(domain.Refused),
  )
  let words = string.split(string.lowercase(words), " ")
  use skill <- list.filter_map(listed)
  case dict.get(cards, skill.sha256) {
    Ok(card) if card.name == skill.name ->
      case matches(card, words) {
        True -> Ok(#(skill, card))
        False -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

/// Every word stands somewhere in the name or the description.
fn matches(card: domain.Card, words: List(String)) -> Bool {
  let text = string.lowercase(card.name <> " " <> card.description)
  list.all(words, string.contains(text, _))
}
