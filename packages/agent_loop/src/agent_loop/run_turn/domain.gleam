//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/types.ts, commit 268d05b.
////
//// What one turn exchanges with the outside, and what it decides.

import agent_loop/ports
import agent_loop/tools

/// One line of the journal. The transcript is every `Said` in order.
/// `Dispatched` marks a call as started; `Held` says it did nothing yet because
/// a person has to answer first.
pub type Entry {
  Said(ports.Message)
  Dispatched(call_id: String)
  Held(call_id: String)
}

pub type Finish {
  Stop
  ToolUse
  Length
}

pub type Completion {
  Completion(
    text: String,
    reasoning: String,
    tool_calls: List(ports.ToolCall),
    finish: Finish,
  )
}

/// `number` runs from 1 and counts assistant replies, so it survives a restart.
pub type ModelRequest {
  ModelRequest(
    number: Int,
    messages: List(ports.Message),
    tools: List(tools.Tool),
    max_output_tokens: Int,
  )
}

pub type Control {
  Continue
  StopRequested
  PauseRequested
}

pub type Ports {
  Ports(
    complete: fn(ModelRequest) -> Result(Completion, ports.PortError),
    /// Stores the whole list or nothing. The number is that of the entries
    /// before it; the adapter builds its idempotency key from it.
    record: fn(Int, List(Entry)) -> Result(Nil, ports.PortError),
    execute: fn(List(ports.ToolCall)) -> List(tools.ToolReport),
    control: fn() -> Control,
    steering: fn() -> List(String),
    follow_up: fn() -> List(String),
  )
}

pub type Config {
  Config(
    tools: List(tools.Tool),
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
  /// The output limit cut one reply after another.
  OutputLimitReached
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

/// Tells the model what became of a cut reply without calls. The journal counts
/// such replies by this text.
pub const cut_reply_text =
  "The output limit cut your last reply. Nothing of it was done or shown to the person. Go on in smaller steps: give a short answer or make one tool call."

/// More cut replies in a row end the turn.
pub const cut_replies_limit = 3

pub fn uncertain(content: String) -> Bool {
  content == tools.sandbox_unavailable_text
  || content == unknown_outcome_text
  || content == crashed_text
  || content == missing_report_text
}

pub const crashed_text = "инструмент упал в своём процессе"

pub const unknown_outcome_text =
  "исход неизвестен: движок прервался во время вызова, повторно не выполнялся"

pub const missing_report_text = "нет отчёта: инструмент не сообщил результат"

pub const invalid_arguments_text = "аргументы вызова не являются JSON-объектом"
