//// Which personal choices a settings write keeps.

import gleam/list
import gleam/option.{type Option, None, Some}
import person_autonomy.{AskMe, Final, Machine, Review}

pub type Aspect =
  person_autonomy.Aspect

pub type Mode =
  person_autonomy.Mode

pub type Value =
  person_autonomy.Value

pub type ModeChange {
  KeepMode
  SaveMode
  ReplaceMode
}

/// Choosing the implicit default saves it without clearing overrides. Only
/// a different effective mode clears aspect differences and tool rules.
pub fn mode_change(chosen: Option(Mode), mode: Mode) -> ModeChange {
  let default = person_autonomy.default_mode
  case chosen {
    Some(current) if current == mode -> KeepMode
    None if mode == default -> SaveMode
    Some(_) | None -> ReplaceMode
  }
}

pub fn follows_mode(
  chosen: Option(Mode),
  aspect: Aspect,
  value: Value,
) -> Bool {
  let mode = option.unwrap(chosen, person_autonomy.default_mode)
  let kept = value == AskMe && list.contains([Review, Final, Machine], aspect)
  !kept && value == person_autonomy.mode_value(mode, aspect)
}
