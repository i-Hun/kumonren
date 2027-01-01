//// What the agent reads of a person's schedules.

import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/schedule_text
import hub/support
import triggers

/// 2026-01-01 00:00:00 UTC.
const new_year = 1_767_225_600

pub fn the_list_has_all_live_schedules_and_a_few_finished_ones_test() -> Nil {
  use database <- support.with_database
  let person = support.fresh("person")
  let add = fn(name, plan) {
    let draft =
      triggers.draft(None, name, "Look", None, plan, None, triggers.kept)
    let assert Ok(_) =
      triggers.create(database, person_id: person, draft:, now: new_year)
    Nil
  }
  add("Daily", triggers.cron("@daily", "UTC"))
  add("Event", triggers.event(triggers.standard, None))
  int.range(from: 1, to: 13, with: Nil, run: fn(_, number) {
    add("Once " <> int.to_string(number), triggers.once(new_year + number))
  })
  let assert Ok(_) = triggers.fire(database, now: new_year + 60)
  add("Later", triggers.once(new_year + 120))
  let assert Ok(all) = triggers.of_person(database, person)
  assert list.length(all) == 15
  let listed = schedule_text.lines(all)
  let has = fn(name, rest) {
    string.contains(listed, "\"" <> name <> "\": " <> rest)
  }
  assert has("Daily", "cron")
  assert has("Event", "on an event\n")
  assert has("Later", "once, next ")
  // The newest ten of twelve.
  assert has("Once 12", "once, finished")
  assert has("Once 3", "once, finished")
  assert !has("Once 2", "") && !has("Once 1", "")
  assert string.ends_with(
    listed,
    "\n2 older finished schedules are not listed here.",
  )
  let assert [daily, ..] = list.reverse(all)
  assert !string.contains(schedule_text.lines([daily]), "finished")
  list.each(all, fn(one) { triggers.remove(database, person, one.id) })
}
