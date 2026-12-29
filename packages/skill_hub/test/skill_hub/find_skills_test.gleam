//// Behaviour of the search with a fake store.

import gleam/dict
import gleam/list
import skill_hub
import skill_hub/domain.{Card, Listed}
import skill_hub/fake
import skill_hub/ports

fn holding() -> skill_hub.Store {
  let shared = [#("team/sales", "quote")]
  ports.Store(
    ..fake.unreachable(),
    list_shared: fn(scopes) {
      assert scopes == ["team/finance"]
      Ok(ports.Reach(shared:, archived: [#("team/finance", "put-away")]))
    },
    list_label: fn(scopes, singles, label) {
      assert #(scopes, singles, label)
        == #(["team/finance"], shared, "production")
      Ok([
        Listed("team/finance", "month-report", 2, "a"),
        Listed("team/finance", "past-the-check", 1, "b"),
        Listed("team/finance", "other-card", 1, "c"),
        Listed("team/sales", "quote", 5, "d"),
        Listed("team/finance", "put-away", 1, "e"),
      ])
    },
    find_cards: fn(digests) {
      assert digests == ["a", "b", "c", "d"]
      Ok(
        dict.from_list([
          #("a", Card("month-report", "Makes the report of a Month.", False)),
          #("c", Card("month-report", "Belongs to another skill.", False)),
          #("d", Card("quote", "Writes an offer, not a report.", True)),
        ]),
      )
    },
  )
}

fn find(words: String) -> List(String) {
  let assert Ok(found) =
    skill_hub.find_skills(
      holding(),
      scopes: ["team/finance"],
      label: "production",
      words:,
    )
  list.map(found, fn(skill) { skill.name })
}

pub fn own_and_shared_skills_come_with_their_cards_test() -> Nil {
  assert skill_hub.find_skills(
      holding(),
      scopes: ["team/finance"],
      label: "production",
      words: "",
    )
    == Ok([
      skill_hub.Found(
        scope: "team/finance",
        name: "month-report",
        description: "Makes the report of a Month.",
        version: 2,
        sha256: "a",
        agent: False,
      ),
      skill_hub.Found(
        scope: "team/sales",
        name: "quote",
        description: "Writes an offer, not a report.",
        version: 5,
        sha256: "d",
        agent: True,
      ),
    ])
}

pub fn every_word_has_to_match_test() -> Nil {
  assert find("report") == ["month-report", "quote"]
  assert find("REPORT month") == ["month-report"]
  assert find("  offer ") == ["quote"]
  assert find("offer month") == []
}

pub fn a_refusal_of_a_store_is_passed_on_test() -> Nil {
  let refused = Error(skill_hub.Refused(fake.unused))
  use store <- list.each([
    ports.Store(..holding(), list_shared: fn(_) { Error(fake.unused) }),
    ports.Store(..holding(), list_label: fn(_, _, _) { Error(fake.unused) }),
    ports.Store(..holding(), find_cards: fn(_) { Error(fake.unused) }),
  ])
  assert skill_hub.find_skills(
      store,
      scopes: ["team/finance"],
      label: "production",
      words: "",
    )
    == refused
}
