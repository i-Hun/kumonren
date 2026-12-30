//// Slice: published skills in the given scopes, optionally including shares.

import gleam/dict
import gleam/list
import gleam/result
import gleam/string
import skill_hub/domain
import skill_hub/ports

/// Every word of `words` has to match; without words all skills do.
pub type Command {
  Command(scopes: List(String), label: String, words: String)
}

pub fn owned_only(store: ports.Store(refusal)) -> ports.Store(refusal) {
  ports.Store(..store, list_label: fn(scopes, _, label) {
    store.list_label(scopes, [], label)
  })
}

/// A version that was published past the check has no card and is left out,
/// because nobody can use it.
pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(List(#(domain.Listed, domain.Card)), domain.Refusal(refusal)) {
  let Command(scopes:, label:, words:) = command
  let found = {
    use reach <- result.try(store.list_shared(scopes))
    use listed <- result.try(store.list_label(scopes, reach.shared, label))
    let listed =
      list.filter(listed, fn(skill) {
        !list.contains(reach.archived, #(skill.scope, skill.name))
      })
    use cards <- result.map(
      store.find_cards(list.map(listed, fn(skill) { skill.sha256 })),
    )
    #(listed, cards)
  }
  use #(listed, cards) <- result.map(found |> result.map_error(domain.Refused))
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
