//// The decisions of a person's settings before committing changes.

import autonomy/write/decision.{KeepMode, ReplaceMode, SaveMode}
import gleam/option.{None, Some}
import person_autonomy.{AgentDecides, AskMe, Full, Limited, Sched, Yolo}

pub fn another_mode_replaces_the_one_in_use_test() -> Nil {
  assert decision.mode_change(Some(Limited), Full) == ReplaceMode
  assert decision.mode_change(Some(Full), Yolo) == ReplaceMode
  assert decision.mode_change(None, Limited) == ReplaceMode
}

pub fn choosing_an_explicit_mode_again_does_not_change_it_test() -> Nil {
  assert decision.mode_change(Some(Full), Full) == KeepMode
}

pub fn choosing_the_implicit_mode_saves_it_without_clearing_changes_test() -> Nil {
  assert decision.mode_change(None, Full) == SaveMode
}

pub fn only_a_difference_is_kept_test() -> Nil {
  assert !decision.follows_mode(Some(Limited), Sched, AgentDecides)
  assert decision.follows_mode(Some(Limited), Sched, AskMe)
  assert decision.follows_mode(None, Sched, AgentDecides)
  assert !decision.follows_mode(None, Sched, AskMe)
}
