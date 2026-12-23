//// How much the personal agent guides its model, and what that changes in the
//// hub: how early the working copy is reduced. It changes no right and is in
//// no token of a turn.

import gleam/bool
import history

pub type ModelProfile {
  /// Strong models.
  Free
  /// Weaker or local models.
  Guided
}

/// Below it half of the input holds no message and no summary.
const halved_tokens_minimum = 16

/// The name of the profile in the settings and in the claim reply.
pub fn name(profile: ModelProfile) -> String {
  case profile {
    Free -> "free"
    Guided -> "guided"
  }
}

pub fn read(name: String) -> Result(ModelProfile, Nil) {
  case name {
    "free" -> Ok(Free)
    "guided" -> Ok(Guided)
    _ -> Error(Nil)
  }
}

/// A tool result longer than this is shortened in the working copy. A share of
/// the input: a quarter lets two results and the task fit.
pub fn result_bytes(profile: ModelProfile, input_tokens: Int) -> Int {
  case profile {
    Free -> input_tokens / 4
    Guided -> input_tokens / 8
  }
}

/// `within` plans the working copy against a limit. A guided model has its
/// older work summarised when the copy passes half of the input. A copy that
/// cannot get below that is planned against the whole input, so no guided turn
/// ends as too large where a free one would go on.
pub fn plan(
  profile: ModelProfile,
  input_tokens: Int,
  within: fn(Int) -> Result(history.Context, history.Refusal),
) -> Result(history.Context, history.Refusal) {
  use <- bool.lazy_guard(
    profile == Free || input_tokens < halved_tokens_minimum,
    fn() { within(input_tokens) },
  )
  case within(input_tokens / 2) {
    Ok(history.TooLarge(..)) -> within(input_tokens)
    other -> other
  }
}
