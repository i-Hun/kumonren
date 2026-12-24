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

/// Below it a quarter of the input holds no message and no summary.
const halved_tokens_minimum = 32

/// Room for the tools, the task and a few steps beside the answer.
const input_tokens_minimum = 8192

/// A request is JSON inside JSON, at most twice as long, and has to stay under
/// the body limit of the engine routes.
const context_tokens_maximum = 450_000

/// What a model request may hold: the context of the model without the room for
/// its answer.
pub fn input_tokens(context: Int, output: Int) -> Result(Int, Nil) {
  let input = context - output
  case input >= input_tokens_minimum && context <= context_tokens_maximum {
    True -> Ok(input)
    False -> Error(Nil)
  }
}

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
