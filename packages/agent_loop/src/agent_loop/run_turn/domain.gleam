//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/types.ts, commit 268d05b.
////
//// What one turn exchanges with the outside, and what it decides.

import agent_loop/ports
import agent_loop/tools
import gleam/option.{type Option, None, Some}
import gleam/set.{type Set}

/// One line of the journal. The transcript is every `Said` in order.
/// `Dispatched` marks a call as started; `Held` says it did nothing yet because
/// a person has to answer first.
pub type Entry {
  Said(ports.Message)
  Dispatched(call_id: String)
  Held(call_id: String)
}

pub fn is_held(entry: Entry) -> Bool {
  case entry {
    Held(_) -> True
    Said(_) | Dispatched(_) -> False
  }
}

/// Why the model stopped writing. `Length` means that the output limit cut its
/// reply.
pub type Finish {
  Stop
  ToolUse
  Length
}

/// One reply of the model. `reasoning` is "" when it gave none.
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
    repeated_reads: Set(String),
    tool_diagnostics: List(#(String, String)),
    tools: List(tools.Tool),
    max_output_tokens: Int,
  )
}

/// What people want from a running turn. A stop answers the open calls as
/// aborted; a pause leaves them open.
pub type Control {
  Continue
  StopRequested
  PauseRequested
}

pub type KeyedResume {
  KeyedResume(
    matches: fn(ports.ToolCall) -> Bool,
    run: fn(ports.ToolCall, Bool) -> List(tools.ToolReport),
  )
}

pub fn matches_keyed(keyed: Option(KeyedResume), call: ports.ToolCall) -> Bool {
  case keyed {
    Some(resume) -> resume.matches(call)
    None -> False
  }
}

/// All that a turn needs from outside. The loop itself has no clock and no
/// network.
pub type Ports {
  Ports(
    complete: fn(ModelRequest) -> Result(Completion, ports.PortError),
    /// Append ordinary entries and then corrections in one write. Only this
    /// write acknowledges the sequences returned by `steering`.
    record: fn(Int, List(Entry), List(#(Int, String))) ->
      Result(Nil, ports.PortError),
    execute: fn(List(ports.ToolCall)) -> List(tools.ToolReport),
    /// The separate lookup for a keyed exclusive call that was dispatched
    /// before re-entry. The flag says whether a prior dispatch is still open.
    resume_keyed: Option(KeyedResume),
    control: fn() -> Control,
    steering: fn() -> Result(List(#(Int, String)), ports.PortError),
    steer_policy: SteerPolicy,
  )
}

pub fn with_additional_keyed_resume(
  ports: Ports,
  matches matches: fn(ports.ToolCall) -> Bool,
  resume resume: fn(ports.ToolCall, Bool) -> List(tools.ToolReport),
) -> Ports {
  let lookup = case ports.resume_keyed {
    None -> KeyedResume(matches:, run: resume)
    Some(prior) ->
      KeyedResume(
        matches: fn(call) { prior.matches(call) || matches(call) },
        run: fn(call, started) {
          case prior.matches(call) {
            True -> prior.run(call, started)
            False -> resume(call, started)
          }
        },
      )
  }
  Ports(..ports, resume_keyed: Some(lookup))
}

/// What happens to the calls of a reply that did not start yet when a person
/// sends a correction.
pub type SteerPolicy {
  SkipBatches
  /// The correction waits until all calls of the reply are done.
  FinishBatches
}

/// The limits of one turn. `request_limit` counts the answers in its journal,
/// also those from before a restart.
pub type Config {
  Config(
    tools: List(tools.Tool),
    request_limit: Int,
    context_window: Int,
    max_output_tokens: Int,
  )
}

/// Why a turn failed without an answer.
pub type Failure {
  ModelUnavailable
  ModelDenied(code: String)
  TooManyRequests
  /// The working copy cannot be made to fit the model. Nothing was sent.
  ContextTooLarge
  /// The output limit cut one reply after another.
  OutputLimitReached
}

/// How one run ended. After `Paused` and `WaitingForHuman` the same journal can
/// go on.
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

/// `entries` is the whole journal as far as it was recorded.
pub type RunResult {
  RunResult(outcome: Outcome, entries: List(Entry))
}

/// The result of a call that follows a failed change or an unknown outcome in
/// the same reply.
pub const not_run_text =
  "Not run: an earlier call of this reply failed, was interrupted or has an unknown outcome."

/// The result of a call that a stop of the turn left without one.
pub const aborted_text = "прервано"

/// The result of a call that did not start because a correction came first.
pub const skipped_text = "Skipped: the user sent a correction."

/// The result of every call in a reply that the output limit cut. None of them
/// ran.
pub const length_text = "не выполнено: ответ обрезан лимитом вывода"

/// Tells the model what became of a cut reply without calls. The journal counts
/// such replies by this text.
pub const cut_reply_text =
  "The output limit cut your last reply. It was not accepted as the final answer. Give a short, self-contained answer or make one tool call."

/// Tells the model that its reply had neither words nor a call. The journal
/// counts such replies by this text.
pub const empty_reply_text =
  "Your last reply was empty. Give a short answer or make one tool call."

/// What the journal holds in place of an empty reply: some providers refuse a
/// message without text.
pub const empty_reply_mark = "…"

/// So many unusable replies in a row are asked again.
pub const unusable_replies_limit = 3

/// Whether the text of an error says that the call may have had an effect.
pub fn uncertain(content: String) -> Bool {
  content == tools.sandbox_unavailable_text
  || content == unknown_outcome_text
  || content == crashed_text
  || content == missing_report_text
}

/// The error of a tool whose process died. It may have had an effect.
pub const crashed_text = "инструмент упал в своём процессе"

/// The result of a call that was started before a restart. It may have run and
/// is not run again.
pub const unknown_outcome_text =
  "исход неизвестен: движок прервался во время вызова, повторно не выполнялся"

/// The result of a call that ran without a report. It may have had an effect.
pub const missing_report_text = "нет отчёта: инструмент не сообщил результат"

/// The result of a call whose arguments are not a JSON object. It did not run.
pub const invalid_arguments_text = "аргументы вызова не являются JSON-объектом"
