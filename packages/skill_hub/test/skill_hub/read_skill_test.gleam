//// Behaviour of the read slice with a fake store.

import gleam/option.{type Option, None, Some}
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
    find_card: fn(digest) {
      assert digest == "abc"
      Ok(card)
    },
  )
}

pub fn a_skill_comes_with_its_card_and_files_test() {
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
      ),
    )
}

pub fn a_text_without_its_card_is_not_given_out_test() {
  assert read(holding(None)) == Error(skill_hub.NeverChecked)
  let other = domain.Card(..fake.card, name: "year-report")
  assert read(holding(Some(other))) == Error(skill_hub.NeverChecked)
}

pub fn a_refusal_of_a_store_is_passed_on_test() {
  let refused = Error(skill_hub.Refused(fake.unused))
  assert read(fake.unreachable()) == refused
  let store =
    ports.Store(..holding(None), find_card: fn(_) { Error(fake.unused) })
  assert read(store) == refused
}
