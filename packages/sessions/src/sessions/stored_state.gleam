//// The state of a turn as the columns of its row hold it. Pure.

import gleam/option.{type Option, None, Some}
import sessions/domain.{type State, Done, Failed, Running, Stopped, Stopping}

/// Why the columns of a turn hold no state: the text is unknown, or the other
/// columns contradict it.
pub type Defect {
  RunningWithOutcome
  DoneInconsistent
  FailedInconsistent
  StoppedInconsistent
  UnknownState(text: String)
}

/// For the log. The stored text is not in it.
pub fn defect_to_string(defect: Defect) -> String {
  case defect {
    RunningWithOutcome -> "running turn has an answer or a failure code"
    DoneInconsistent ->
      "done turn needs an answer and a draft, without a code or a stop"
    FailedInconsistent ->
      "failed turn needs exactly one code, no answer and no stop"
    StoppedInconsistent ->
      "stopped turn needs a stop request, without an answer or a code"
    UnknownState(_) -> "unknown turn state"
  }
}

/// The state stored as text, or the defect of an impossible row.
pub fn read(
  state_text state_text: String,
  stop_requested stop_requested: Bool,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(State, Defect) {
  case state_text, stop_requested, failure_code, answer, private_draft {
    "running", False, None, None, None -> Ok(Running)
    "running", True, None, None, None -> Ok(Stopping)
    "running", _, _, _, _ -> Error(RunningWithOutcome)
    "done", False, None, Some(body), Some(draft) -> Ok(Done(body, draft))
    "done", _, _, _, _ -> Error(DoneInconsistent)
    "failed", False, Some(code), None, None -> Ok(Failed(code))
    "failed", _, _, _, _ -> Error(FailedInconsistent)
    "stopped", True, None, None, None -> Ok(Stopped)
    "stopped", _, _, _, _ -> Error(StoppedInconsistent)
    _, _, _, _, _ -> Error(UnknownState(state_text))
  }
}
