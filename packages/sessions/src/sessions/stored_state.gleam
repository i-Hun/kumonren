//// The state of a turn as the columns of its row hold it. Pure.

import gleam/option.{type Option, None, Some}
import sessions/domain.{type State, Done, Failed, Running, Stopped, Stopping}

/// Whether a person asked to stop the turn.
pub type Stop {
  NotRequested
  Requested
}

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
  stop stop: Stop,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(State, Defect) {
  case state_text {
    "running" ->
      case failure_code, answer, private_draft {
        None, None, None ->
          case stop {
            NotRequested -> Ok(Running)
            Requested -> Ok(Stopping)
          }
        _, _, _ -> Error(RunningWithOutcome)
      }
    "done" ->
      case failure_code, answer, private_draft {
        None, Some(body), Some(draft) if stop == NotRequested ->
          Ok(Done(body, draft))
        _, _, _ -> Error(DoneInconsistent)
      }
    "failed" ->
      case failure_code, answer, private_draft {
        Some(code), None, None if stop == NotRequested -> Ok(Failed(code))
        _, _, _ -> Error(FailedInconsistent)
      }
    "stopped" ->
      case failure_code, answer, private_draft {
        None, None, None if stop == Requested -> Ok(Stopped)
        _, _, _ -> Error(StoppedInconsistent)
      }
    _ -> Error(UnknownState(state_text))
  }
}
