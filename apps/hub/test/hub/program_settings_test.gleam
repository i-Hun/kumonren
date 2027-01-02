//// What the settings of a person decide in a conversation of their key.

import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import hub/person_calls.{type Governed}
import person_autonomy.{
  type Settings, AgentDecides, AskMe, Final, Full, Grow, Limited, Sched, Send,
  Settings, Undo, Unlimited,
}

fn untouched(mode: person_autonomy.Mode) -> Settings {
  Settings(mode:, changes: dict.new(), tools: dict.new())
}

fn of(settings: Settings) -> Governed {
  person_calls.of_settings(Unlimited, settings, None, program: True)
}

fn asked(governed: Governed) -> List(person_autonomy.Aspect) {
  use aspect <- list.filter([Undo, Final, Send])
  person_calls.asks(governed, "crm/drop", Some(aspect))
}

pub fn the_default_mode_asks_a_program_nothing_test() -> Nil {
  assert asked(of(untouched(person_autonomy.default_mode))) == []
  // The same settings where the person works themselves.
  let own =
    person_calls.of_settings(
      Unlimited,
      untouched(person_autonomy.default_mode),
      None,
      program: False,
    )
  assert asked(own) == [Final]
}

pub fn what_the_person_chose_is_asked_test() -> Nil {
  assert asked(of(untouched(Limited))) == [Final, Send]
  let by_hand = dict.from_list([#(Undo, AskMe), #(Final, AskMe)])
  assert asked(of(Settings(..untouched(Full), changes: by_hand)))
    == [Undo, Final]
  let rule = fn(value) { dict.from_list([#("crm/drop", value)]) }
  assert asked(of(Settings(..untouched(Full), tools: rule(AskMe))))
    == [Undo, Final, Send]
  assert asked(of(Settings(..untouched(Limited), tools: rule(AgentDecides))))
    == []
}

pub fn a_company_level_holds_over_a_rule_that_lets_test() -> Nil {
  let tools = dict.from_list([#("crm/drop", AgentDecides)])
  let governed =
    person_calls.of_settings(
      person_autonomy.CriticalOnly,
      Settings(..untouched(Full), tools:),
      None,
      program: True,
    )
  assert asked(governed) == [Final]
}

/// Cards and schedules: as much as in Limited mode, and less where the person
/// asks to be asked.
pub fn a_program_decides_no_more_than_in_limited_mode_test() -> Nil {
  let changes = dict.from_list([#(Sched, AgentDecides)])
  let governed = of(Settings(..untouched(Full), changes:))
  let in_limited =
    list.filter(person_autonomy.aspects, fn(aspect) {
      person_autonomy.mode_value(Limited, aspect) == AgentDecides
    })
  assert list.filter(person_autonomy.aspects, person_calls.decides(governed, _))
    == in_limited
  assert !person_calls.leaves(governed, Sched)
  let changes = dict.from_list([#(Grow, AskMe)])
  assert !person_calls.decides(of(Settings(..untouched(Full), changes:)), Grow)
}
