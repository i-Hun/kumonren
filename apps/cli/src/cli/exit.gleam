//// The exit codes. `cli help` and ADR-0089 list them.

pub type Code {
  /// Done. After `send` and `follow`: the turn has an answer.
  Success
  /// The hub refused the request, or answered in a way this client cannot read.
  Refused
  Usage
  /// The turn waits for a yes or an answer of the person.
  Waiting
  TurnFailed
  TurnStopped
  NotSignedIn
  /// No answer from the hub. The request may still have been done.
  NoAnswer
}

pub fn number(code: Code) -> Int {
  case code {
    Success -> 0
    Refused -> 1
    Usage -> 2
    Waiting -> 3
    TurnFailed -> 4
    TurnStopped -> 5
    NotSignedIn -> 6
    NoAnswer -> 7
  }
}
