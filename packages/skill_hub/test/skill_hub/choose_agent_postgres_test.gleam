//// The agent of a conversation on a real PostgreSQL.

import gleam/dict
import gleam/list
import gleam/order
import gleam/string
import gleam/time/timestamp
import skill_hub
import skill_hub/db

pub fn a_conversation_has_one_agent_for_good_test() -> Nil {
  use db <- db.with_db
  let conversation = db.fresh()
  let choose = fn(scope, name) {
    skill_hub.choose_agent(db, conversation:, scope:, name:)
  }
  let read = fn() { skill_hub.chosen_agents(db, [conversation]) }
  assert read() == Ok(dict.new())
  assert choose("team/ops", "on-call") == Ok(True)
  let assert Ok(found) = read()
  let assert Ok(chosen) = dict.get(found, conversation)
  assert #(chosen.scope, chosen.name) == #("team/ops", "on-call")
  // The same choice again changes nothing, and another one is refused.
  assert choose("team/ops", "on-call") == Ok(True)
  assert choose("team/ops", "triage") == Ok(False)
  assert choose("company", "on-call") == Ok(False)
  assert read() == Ok(found)
  assert timestamp.compare(chosen.chosen_at, timestamp.system_time())
    != order.Gt
}

pub fn of_two_agents_chosen_at_once_one_stays_test() -> Nil {
  use db <- db.with_db
  let conversation = db.fresh()
  let choose = fn(name) {
    fn() { skill_hub.choose_agent(db, conversation:, scope: "company", name:) }
  }
  let answers = db.at_once([choose("one"), choose("two")])
  assert list.count(answers, fn(answer) { answer == Ok(True) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(False) }) == 1
}

pub fn the_agents_of_many_conversations_are_read_at_once_test() -> Nil {
  use db <- db.with_db
  let #(one, two, none) = #(db.fresh(), db.fresh(), db.fresh())
  let assert Ok(True) =
    skill_hub.choose_agent(db, conversation: one, scope: "company", name: "a")
  let assert Ok(True) =
    skill_hub.choose_agent(db, conversation: two, scope: "team/x", name: "b")
  let assert Ok(found) = skill_hub.chosen_agents(db, [one, two, none])
  assert dict.to_list(found)
    |> list.map(fn(entry) { #(entry.0, { entry.1 }.scope, { entry.1 }.name) })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
    == list.sort([#(one, "company", "a"), #(two, "team/x", "b")], fn(a, b) {
      string.compare(a.0, b.0)
    })
}
