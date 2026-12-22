//// Public entry of the agent loop. Other packages import only this file.

import agent_loop/compare_reports/handler
import agent_loop/domain
import agent_loop/ports
import agent_loop/run_turn/domain as turn
import agent_loop/run_turn/handler as turn_handler
import agent_loop/run_turn/processes
import agent_loop/sandbox_tools/handler as sandbox_handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/tools
import agent_loop/wire
import gleam/json

pub type Task =
  domain.Task

pub type Ports =
  ports.Ports

pub type Request =
  ports.Request

pub type Message =
  ports.Message

pub type Tool =
  ports.Tool

pub type ToolCall =
  ports.ToolCall

pub type Reply =
  ports.Reply

pub type ReadRequest =
  ports.ReadRequest

pub type PortError =
  ports.PortError

pub type Outcome =
  ports.Outcome

pub type Answer =
  domain.Answer

pub type Refusal =
  domain.Refusal

pub type Failure {
  /// The turn failed and the hub knows it.
  Refused(Refusal)
  /// `finish` was not confirmed; the state of the turn in the hub may be
  /// unknown.
  NotFinished(PortError)
}

pub fn task(report_a report_a: String, report_b report_b: String) -> Task {
  domain.Task(report_a:, report_b:)
}

pub fn ports(
  complete complete: fn(Request) -> Result(Reply, PortError),
  call_tool call_tool: fn(ReadRequest) -> Result(String, PortError),
  finish finish: fn(Outcome) -> Result(Nil, PortError),
) -> Ports {
  ports.Ports(complete:, call_tool:, finish:)
}

pub fn reply(
  text text: String,
  tool_calls tool_calls: List(ToolCall),
) -> Reply {
  ports.Reply(text:, tool_calls:)
}

pub fn tool_call(
  id id: String,
  name name: String,
  arguments arguments: String,
) -> ToolCall {
  ports.ToolCall(id:, name:, arguments:)
}

pub fn unavailable() -> PortError {
  ports.Unavailable
}

pub fn denied(code code: String) -> PortError {
  ports.Denied(code)
}

pub fn outcome(outcome: Outcome) -> Result(Answer, Refusal) {
  case outcome {
    ports.Answered(answer) -> Ok(answer)
    ports.Failed(refusal) -> Error(refusal)
  }
}

pub fn refusal_code(refusal: Refusal) -> String {
  domain.refusal_code(refusal)
}

pub fn messages_json(messages: List(Message)) -> String {
  wire.messages_json(messages)
}

pub fn tools_json(tools: List(Tool)) -> String {
  wire.tools_json(tools)
}

pub fn answer_json(answer: Answer) -> String {
  wire.answer_json(answer)
}

pub fn compare_reports(
  ports ports: Ports,
  task task: Task,
) -> Result(Answer, Failure) {
  case handler.handle(ports, task, domain.request_limit) {
    Ok(answer) -> Ok(answer)
    Error(handler.Refused(refusal)) -> Error(Refused(refusal))
    Error(handler.NotFinished(error)) -> Error(NotFinished(error))
  }
}

// The turn loop. Not yet connected to the engine.

pub type TurnEntry =
  turn.Entry

pub type TurnTool =
  tools.Tool

pub type Completion =
  turn.Completion

pub type Finish =
  turn.Finish

pub type ModelRequest =
  turn.ModelRequest

pub type Control =
  turn.Control

pub type ToolReport =
  tools.ToolReport

pub type TurnPorts =
  turn.Ports

pub type TurnConfig =
  turn.Config

/// How one run of a turn ended.
pub type TurnEnd {
  TurnFinished(text: String)
  TurnStopped
  TurnPaused
  TurnWaitingForHuman
  TurnBudgetExhausted
  TurnRequestLimitReached
  TurnModelUnavailable
  TurnModelDenied(code: String)
  TurnJournalLost(PortError)
}

pub type TurnResult {
  TurnResult(end: TurnEnd, entries: List(TurnEntry))
}

/// Start a turn or continue its saved journal. `entries` is the journal of ONE
/// turn, never of a whole session: `request_limit` counts every assistant
/// answer in it.
pub fn run_turn(
  ports: TurnPorts,
  config: TurnConfig,
  entries: List(TurnEntry),
) -> TurnResult {
  let result = turn_handler.run(ports, config, entries)
  let end = case result.outcome {
    turn.Finished(text) -> TurnFinished(text)
    turn.Stopped -> TurnStopped
    turn.Paused -> TurnPaused
    turn.WaitingForHuman -> TurnWaitingForHuman
    turn.BudgetExhausted -> TurnBudgetExhausted
    turn.Failed(turn.TooManyRequests) -> TurnRequestLimitReached
    turn.Failed(turn.ModelUnavailable) -> TurnModelUnavailable
    turn.Failed(turn.ModelDenied(code)) -> TurnModelDenied(code)
    turn.JournalLost(error) -> TurnJournalLost(error)
  }
  TurnResult(end:, entries: result.entries)
}

/// `record` stores the whole list or nothing.
pub fn turn_ports(
  complete complete: fn(ModelRequest) -> Result(Completion, PortError),
  record record: fn(List(TurnEntry)) -> Result(Nil, PortError),
  execute execute: fn(List(ToolCall)) -> List(ToolReport),
  control control: fn() -> Control,
  steering steering: fn() -> List(String),
  follow_up follow_up: fn() -> List(String),
) -> TurnPorts {
  turn.Ports(complete:, record:, execute:, control:, steering:, follow_up:)
}

pub fn turn_config(
  tools tools: List(TurnTool),
  request_limit request_limit: Int,
  context_window context_window: Int,
  max_output_tokens max_output_tokens: Int,
) -> TurnConfig {
  turn.Config(tools:, request_limit:, context_window:, max_output_tokens:)
}

/// A tool that only reads: its calls may run at the same time.
pub fn shared_tool(
  name: String,
  description: String,
  parameters: json.Json,
) -> TurnTool {
  tools.Tool(name:, description:, parameters:, mode: tools.Shared)
}

/// A tool with an effect.
pub fn exclusive_tool(
  name: String,
  description: String,
  parameters: json.Json,
) -> TurnTool {
  tools.Tool(name:, description:, parameters:, mode: tools.Exclusive)
}

/// Each call in its own process; `stop` kills the unfinished ones.
pub fn execute_in_processes(
  run_one: fn(ToolCall) -> ToolReport,
  stop: fn() -> Bool,
  poll_ms: Int,
) -> fn(List(ToolCall)) -> List(ToolReport) {
  processes.execute(run_one, stop, poll_ms)
}

pub fn completion(
  text: String,
  tool_calls: List(ToolCall),
  finish: Finish,
) -> Completion {
  turn.Completion(text:, tool_calls:, finish:)
}

pub fn stopped() -> Finish {
  turn.Stop
}

pub fn tool_use() -> Finish {
  turn.ToolUse
}

pub fn length_limit() -> Finish {
  turn.Length
}

pub fn continue_turn() -> Control {
  turn.Continue
}

pub fn stop_turn() -> Control {
  turn.StopRequested
}

pub fn pause_turn() -> Control {
  turn.PauseRequested
}

pub fn returned(call_id: String, content: String) -> ToolReport {
  tools.Returned(call_id, content)
}

pub fn errored(call_id: String, message: String) -> ToolReport {
  tools.Errored(call_id, message)
}

pub fn aborted(call_id: String) -> ToolReport {
  tools.Aborted(call_id)
}

pub fn needs_human(call_id: String) -> ToolReport {
  tools.NeedsHuman(call_id)
}

pub fn system_message(text: String) -> Message {
  ports.System(text)
}

pub fn user_message(text: String) -> Message {
  ports.User(text)
}

pub fn assistant_message(text: String, tool_calls: List(ToolCall)) -> Message {
  ports.Assistant(text, tool_calls)
}

pub fn tool_result_message(call_id: String, content: String) -> Message {
  ports.ToolResult(call_id, content)
}

pub fn read_message(
  message: Message,
  system system: fn(String) -> a,
  user user: fn(String) -> a,
  assistant assistant: fn(String, List(ToolCall)) -> a,
  tool_result tool_result: fn(String, String) -> a,
) -> a {
  case message {
    ports.System(text) -> system(text)
    ports.User(text) -> user(text)
    ports.Assistant(text, calls) -> assistant(text, calls)
    ports.ToolResult(call_id, content) -> tool_result(call_id, content)
  }
}

pub fn said(message: Message) -> TurnEntry {
  turn.Said(message)
}

pub fn dispatched(call_id: String) -> TurnEntry {
  turn.Dispatched(call_id)
}

pub fn held(call_id: String) -> TurnEntry {
  turn.Held(call_id)
}

/// How an adapter stores a journal entry.
pub fn read_entry(
  entry: TurnEntry,
  said said: fn(Message) -> a,
  dispatched dispatched: fn(String) -> a,
  held held: fn(String) -> a,
) -> a {
  case entry {
    turn.Said(message) -> said(message)
    turn.Dispatched(call_id) -> dispatched(call_id)
    turn.Held(call_id) -> held(call_id)
  }
}

// The base tools. Not yet connected to the engine.

pub type SandboxOutput =
  sandbox.Output

pub type SandboxFailure =
  sandbox.Failure

pub fn sandbox_tools() -> List(TurnTool) {
  sandbox_handler.tools()
}

/// `run` runs the text of a command in the sandbox for so many seconds.
pub fn run_sandbox_tool(
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
  call: ToolCall,
) -> ToolReport {
  sandbox_handler.run(sandbox.Sandbox(run:), call)
}

pub fn sandbox_output(
  text text: String,
  exit_code exit_code: Int,
  timed_out timed_out: Bool,
  cut cut: Bool,
) -> SandboxOutput {
  sandbox.Output(text:, exit_code:, timed_out:, cut:)
}

/// The command may have run.
pub fn sandbox_unavailable() -> SandboxFailure {
  sandbox.Unavailable
}

pub fn sandbox_not_running() -> SandboxFailure {
  sandbox.NotRunning
}

pub fn sandbox_refused(detail: String) -> SandboxFailure {
  sandbox.Refused(detail)
}
