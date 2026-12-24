//// Behaviour of the read slice with a fake store.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import registry
import skill_hub
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn read(store: skill_hub.Store) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  skill_hub.read_skill(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
    label: "production",
  )
}

fn holding(card: Option(domain.Card)) -> skill_hub.Store {
  ports.Store(
    ..fake.unreachable(),
    read_label: fn(key, label) {
      assert key == fake.key
      assert label == "production"
      Ok(fake.stored(fake.files()))
    },
    find_cards: fn(digests) {
      assert digests == ["abc"]
      Ok(case card {
        Some(card) -> dict.from_list([#("abc", card)])
        None -> dict.new()
      })
    },
  )
}

pub fn a_skill_comes_with_its_card_and_files_test() -> Nil {
  assert read(holding(Some(fake.card)))
    == Ok(
      skill_hub.Skill(
        name: "month-report",
        description: "Makes the report of a month from its tables.",
        version: 2,
        sha256: "abc",
        files: [
          skill_hub.File("SKILL.md", fake.instructions),
          skill_hub.File("tables/rates.csv", "currency,rate\neur,1\n"),
        ],
        agent: False,
      ),
    )
}

pub fn a_text_without_its_card_is_not_given_out_test() -> Nil {
  assert read(holding(None)) == Error(skill_hub.NeverChecked)
  let other = domain.Card(..fake.card, name: "year-report")
  assert read(holding(Some(other))) == Error(skill_hub.NeverChecked)
}

pub fn a_refusal_of_a_store_is_passed_on_test() -> Nil {
  let refused = Error(skill_hub.Refused(fake.unused))
  assert read(fake.unreachable()) == refused
  let store =
    ports.Store(..holding(None), find_cards: fn(_) { Error(fake.unused) })
  assert read(store) == refused
}

/// Reads as another team, with these skills shared with it.
fn read_as_other(
  store: skill_hub.Store,
  shared: List(#(String, String)),
) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  let store =
    ports.Store(
      ..store,
      list_shared: fn(scopes) {
        assert scopes == ["team/sales"]
        Ok(shared)
      },
      read_label: fn(key: domain.Key, label) {
        case key.scopes == ["team/finance"] {
          True -> store.read_label(key, label)
          False -> Error(registry.NotFound)
        }
      },
    )
  skill_hub.read_skill(
    store,
    scopes: ["team/sales"],
    scope: "team/finance",
    name: "month-report",
    label: "production",
  )
}

pub fn a_shared_skill_is_read_like_an_own_one_test() -> Nil {
  let store = holding(Some(fake.card))
  assert read_as_other(store, [#("team/finance", "month-report")])
    == read(store)
}

pub fn a_skill_that_is_not_shared_is_absent_test() -> Nil {
  use shared <- list.each([
    [],
    [#("team/finance", "year-report")],
    [#("team/legal", "month-report")],
  ])
  assert read_as_other(holding(Some(fake.card)), shared)
    == Error(skill_hub.Refused(registry.NotFound))
}
