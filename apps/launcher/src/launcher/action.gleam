//// What a turn asks of its sandbox, and whether that is over when the driver
//// has answered.

import sandbox.{type Refusal}

/// What is asked of the sandbox. The hub gets its name.
pub type Action {
  Command
  Start
  Stop
  State
}

/// What the answer of the driver says about the work itself.
pub type Completion {
  /// Nothing of it runs any more.
  Finished
  /// Over as soon as the sandbox is stopped.
  WaitForSilence
  /// It may still reach the driver, whatever the sandbox looks like now.
  Unknown
}

pub fn completion(action: Action, outcome: Result(a, Refusal)) -> Completion {
  case action {
    State -> Finished
    Command ->
      case outcome {
        Ok(_)
        | Error(sandbox.InvalidName)
        | Error(sandbox.InvalidCommand)
        | Error(sandbox.NotRunning)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize) -> Finished
        Error(sandbox.Unavailable(_))
        | Error(sandbox.NotReady)
        | Error(sandbox.Failed(_)) -> WaitForSilence
      }
    Start ->
      case outcome {
        // NotReady ends a polling attempt, not a driver call with a lost reply.
        Ok(_)
        | Error(sandbox.InvalidName)
        | Error(sandbox.NotReady)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize) -> Finished
        // A lost change may still reach the driver *after* a state read.
        Error(sandbox.InvalidCommand)
        | Error(sandbox.Unavailable(_))
        | Error(sandbox.NotRunning)
        | Error(sandbox.Failed(_)) -> Unknown
      }
    Stop ->
      case outcome {
        Ok(_) -> WaitForSilence
        Error(sandbox.InvalidName) -> Finished
        // As for a start.
        Error(sandbox.InvalidCommand)
        | Error(sandbox.Unavailable(_))
        | Error(sandbox.NotRunning)
        | Error(sandbox.NotReady)
        | Error(sandbox.UnknownImage)
        | Error(sandbox.UnknownSize)
        | Error(sandbox.OtherImage)
        | Error(sandbox.OtherSize)
        | Error(sandbox.Failed(_)) -> Unknown
      }
  }
}
