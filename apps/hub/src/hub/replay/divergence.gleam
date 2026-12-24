//// The first difference between a replay and what the hub saved. The text says
//// what was expected and what came, and never a private text.

import gleam/int

/// Step 0 covers loading and the opening.
pub type Divergence {
  Divergence(step: Int, cause: Cause)
}

/// What did not fit.
pub type Cause {
  // What the hub saved cannot be replayed.
  TurnNotRead
  JournalNotRead
  SendsNotRead
  QuestionsNotRead
  NoPaidAnswer
  TurnNotEnded
  NoOpening
  UnknownBatch
  UnknownEvent
  MixedBatch
  UnknownCall
  NoToolOutcomes
  OtherReports
  NoAnswerLeft
  AnswerLeft
  OtherAnswer
  AnswerNotDecoded
  // The loop did something else.
  OtherAction(expected: Action, actual: Action)
  OtherNumber(expected: Int, actual: Int)
  OtherField(RequestField)
  /// `event` counts from the opening. The kinds may be the same.
  OtherEntry(event: Int, expected: EntryKind, actual: EntryKind)
  OtherPosition(expected: Int, actual: Int)
  OtherCalls
  OtherJournal
  // The turn ended in another way.
  OtherResult
  NotFinished
  NotStopped
  StopNotJournaled
}

/// What the loop does next, as seen from its ports.
pub type Action {
  ModelRequest
  Dispatch
  JournalWrite
  End
}

/// The part of a model request that differs.
pub type RequestField {
  OutputLimit
  Tools
  Messages
}

/// The kind of a journal entry, without its text.
pub type EntryKind {
  SystemMessage
  UserMessage
  AssistantMessage
  ToolResult
  DispatchMarker
  HeldCall
  EndOfBatch
}

/// One line for the terminal. It holds no text of the turn.
pub fn to_string(divergence: Divergence) -> String {
  let #(expected, actual) = sides(divergence.cause)
  "step "
  <> int.to_string(divergence.step)
  <> ": expected "
  <> expected
  <> "; actual "
  <> actual
}

/// What was expected and what came.
fn sides(cause: Cause) -> #(String, String) {
  case cause {
    TurnNotRead -> #("saved turn", "missing or unreadable")
    JournalNotRead -> #("replay journal", "missing, legacy or incomplete")
    SendsNotRead -> #("model sends", "unreadable audit")
    QuestionsNotRead -> #("questions", "unreadable")
    NoPaidAnswer -> #("paid answer", "missing or unsupported")
    TurnNotEnded -> #("done or stopped", "unsupported turn state")
    NoOpening -> #("saved opening", "missing or unsupported")
    UnknownBatch -> #("supported batch", "missing or invalid input")
    UnknownEvent -> #("journal message", "unsupported event")
    MixedBatch -> #("dispatch markers", "mixed batch")
    UnknownCall -> #("known call", "unknown id")
    NoToolOutcomes -> #("tool outcomes", "none")
    OtherReports -> #("ordered tool reports", "different or missing outcomes")
    NoAnswerLeft -> #("model answer", "none")
    AnswerLeft -> #("end", "unused model answer")
    OtherAnswer -> #("matching request id and model", "different paid answer")
    AnswerNotDecoded -> #("model output", "invalid answer")
    OtherAction(expected:, actual:) -> #(action(expected), action(actual))
    OtherNumber(expected:, actual:) -> #(
      "request " <> int.to_string(expected),
      "request " <> int.to_string(actual),
    )
    OtherField(field) -> #(
      "saved request " <> request_field(field),
      "different " <> request_field(field),
    )
    OtherEntry(event:, expected:, actual:) -> #(
      "event " <> int.to_string(event) <> " " <> entry_kind(expected),
      entry_kind(actual) <> " (kind or content differs)",
    )
    OtherPosition(expected:, actual:) -> #(
      "position " <> int.to_string(expected),
      "position " <> int.to_string(actual),
    )
    OtherCalls -> #("saved dispatch batch", "different call identity or order")
    OtherJournal -> #("saved journal", "different final journal")
    OtherResult -> #("saved answer", "different final result")
    NotFinished -> #("finished", "other result")
    NotStopped -> #("stop", "other result")
    StopNotJournaled -> #("stop", "journal failure")
  }
}

fn action(action: Action) -> String {
  case action {
    ModelRequest -> "model request"
    Dispatch -> "dispatch"
    JournalWrite -> "journal write"
    End -> "end"
  }
}

fn request_field(field: RequestField) -> String {
  case field {
    OutputLimit -> "output limit"
    Tools -> "tools"
    Messages -> "messages"
  }
}

fn entry_kind(kind: EntryKind) -> String {
  case kind {
    SystemMessage -> "system"
    UserMessage -> "user"
    AssistantMessage -> "assistant"
    ToolResult -> "tool result"
    DispatchMarker -> "dispatch marker"
    HeldCall -> "held call"
    EndOfBatch -> "end of batch"
  }
}
