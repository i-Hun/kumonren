//// How much the personal agent guides its model, and what that changes in the
//// hub: how early the working copy is reduced. It changes no right and is in
//// no token of a turn.

import gleam/bool
import history

/// How much help the model gets from the hub.
pub type ModelProfile {
  /// Strong models.
  Free
  /// Weaker or local models.
  Guided
}

/// The setting names no profile.
pub type ProfileError {
  UnknownProfile(name: String)
}

/// Below it a quarter of the input holds no message and no summary.
const halved_tokens_minimum = 32

/// The name of the profile in the settings and in the claim reply.
pub fn name(profile: ModelProfile) -> String {
  case profile {
    Free -> "free"
    Guided -> "guided"
  }
}

/// The profile with exactly this name.
pub fn read(name: String) -> Result(ModelProfile, ProfileError) {
  case name {
    "free" -> Ok(Free)
    "guided" -> Ok(Guided)
    _ -> Error(UnknownProfile(name))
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
/// older work summarised when the copy passes half of the input, if that is
/// worth a paid request: the summary gets its full share of the half, a
/// sixteenth of the input, and a plan against a quarter has room both for what
/// stays and for the request that summarises the rest. Otherwise the copy is
/// planned against the whole input. A copy that cannot get below half
/// is planned so too, and no guided turn ends as too large where a free one
/// would go on.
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
    Ok(history.Summarize(summary_bytes:, ..)) as halved -> {
      use <- bool.lazy_guard(summary_bytes < input_tokens / 16, fn() {
        within(input_tokens)
      })
      case within(input_tokens / 4) {
        Ok(history.TooLarge(..)) -> within(input_tokens)
        Ok(history.Ready(..)) | Ok(history.Summarize(..)) -> halved
        Error(refusal) -> Error(refusal)
      }
    }
    Ok(history.Ready(..)) as ready -> ready
    Error(refusal) -> Error(refusal)
  }
}
