//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/types.ts, commit 268d05b.
////
//// What one turn exchanges with the outside, and what it decides.

import agent_loop/ports
import gleam/json

/// One line of the journal. The transcript is every `Said` in order.
/// `Dispatched` marks a call as started; `Held` says it did nothing yet because
/// a person has to answer first.
pub type Entry {
  Said(ports.Message)
  Dispatched(call_id: String)
  Held(call_id: String)
}

pub type ToolMode {
  Shared
  Exclusive
}

pub type Tool {
  Tool(name: String, description: String, parameters: json.Json, mode: ToolMode)
}

pub type Finish {
  Stop
  ToolUse
  Length
}

pub type Completion {
  Completion(text: String, tool_calls: List(ports.ToolCall), finish: Finish)
}

/// `number` runs from 1 and counts assistant replies, so it survives a restart.
pub type ModelRequest {
  ModelRequest(
    number: Int,
    messages: List(ports.Message),
    tools: List(Tool),
    max_output_tokens: Int,
  )
}

pub type Control {
  Continue
  StopRequested
  PauseRequested
}

pub type ToolReport {
  Returned(call_id: String, content: String)
  Errored(call_id: String, message: String)
  Aborted(call_id: String)
  /// Nothing was done: the call waits for a person.
  NeedsHuman(call_id: String)
}

pub type Ports {
  Ports(
    complete: fn(ModelRequest) -> Result(Completion, ports.PortError),
    /// Stores the whole list or nothing. The number is that of the entries
    /// before it; the adapter builds its idempotency key from it.
    record: fn(Int, List(Entry)) -> Result(Nil, ports.PortError),
    execute: fn(List(ports.ToolCall)) -> List(ToolReport),
    control: fn() -> Control,
    steering: fn() -> List(String),
    follow_up: fn() -> List(String),
  )
}

pub type Config {
  Config(
    tools: List(Tool),
    request_limit: Int,
    context_window: Int,
    max_output_tokens: Int,
  )
}

pub type Failure {
  ModelUnavailable
  ModelDenied(code: String)
  TooManyRequests
  /// The working copy cannot be made to fit the model. Nothing was sent.
  ContextTooLarge
}

pub type Outcome {
  Finished(text: String)
  Stopped
  Paused
  WaitingForHuman
  /// `code` says which budget: of the user or of the turn.
  BudgetExhausted(code: String)
  Failed(Failure)
  JournalLost(ports.PortError)
}

pub type RunResult {
  RunResult(outcome: Outcome, entries: List(Entry))
}

pub const effect_limit_text =
  "не выполнено: один вызов с эффектом на ответ модели"

pub const aborted_text = "прервано"

pub const skipped_text = "пропущено: пришло новое сообщение пользователя"

pub const length_text = "не выполнено: ответ обрезан лимитом вывода"

pub const unknown_outcome_text =
  "исход неизвестен: движок прервался во время вызова, повторно не выполнялся"

pub const missing_report_text = "нет отчёта: инструмент не сообщил результат"

pub const invalid_arguments_text = "аргументы вызова не являются JSON-объектом"
