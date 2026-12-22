//// Public entry of the agent loop. Other packages import only this file.

import agent_loop/compare_reports/handler as compare_reports
import agent_loop/compare_reports/prompt
import agent_loop/domain
import agent_loop/ports
import agent_loop/prepare_request/handler as prepare_request
import agent_loop/run_turn/calls
import agent_loop/run_turn/domain as turn
import agent_loop/run_turn/handler as turn_handler
import agent_loop/run_turn/processes
import agent_loop/sandbox_tools/handler as sandbox_handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/tools
import agent_loop/wire
import gleam/json
import gleam/list

pub type Task =
  domain.Task

pub type Message =
  ports.Message

pub type ToolCall =
  ports.ToolCall

pub type PortError =
  ports.PortError

pub type Answer =
  domain.Answer

pub type Refusal =
  domain.Refusal

pub fn task(report_a report_a: String, report_b report_b: String) -> Task {
  domain.Task(report_a:, report_b:)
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

/// `Error(Nil)` when the outcome may be unknown.
pub fn denied_code(error: PortError) -> Result(String, Nil) {
  case error {
    ports.Denied(code:) -> Ok(code)
    ports.Unavailable -> Error(Nil)
  }
}

pub fn messages_json(messages: List(Message)) -> String {
  wire.messages_json(messages)
}

pub fn tools_json(tools: List(TurnTool)) -> String {
  list.map(tools, fn(tool) {
    ports.Tool(tool.name, tool.description, tool.parameters)
  })
  |> wire.tools_json
}

/// The first messages of the turn.
pub fn report_messages(task: Task) -> List(Message) {
  prompt.messages(task)
}

pub fn report_tool(task: Task) -> TurnTool {
  let ports.Tool(name:, description:, parameters:) = prompt.tool(task)
  shared_tool(name, description, parameters)
}

/// The report that a call of `report_tool` asks for, or what to tell the model.
pub fn requested_report(task: Task, call: ToolCall) -> Result(String, String) {
  compare_reports.requested(task, call)
}

/// Checks the final text of the turn against its journal.
pub fn report_answer(
  task: Task,
  entries entries: List(TurnEntry),
  text text: String,
) -> Result(Answer, Refusal) {
  compare_reports.handle(task, calls.messages(entries), text)
}

pub fn refusal_code(refusal: Refusal) -> String {
  domain.refusal_code(refusal)
}

pub fn answer_json(answer: Answer) -> String {
  wire.answer_json(answer)
}

pub type Prepared =
  prepare_request.Prepared

pub fn ready(messages: List(Message)) -> Prepared {
  prepare_request.Ready(messages)
}

pub fn summarize(
  through through: Int,
  source source: List(Message),
  tokens tokens: Int,
  bytes bytes: Int,
) -> Prepared {
  prepare_request.Summarize(through:, source:, tokens:, bytes:)
}

/// The messages of the next model request. The older steps are retold and
/// recorded first when the working copy does not fit.
pub fn prepare_request(
  prepare prepare: fn() -> Result(Prepared, PortError),
  summarize summarize: fn(Int, List(Message)) -> Result(String, PortError),
  record record: fn(Int, String) -> Result(Nil, PortError),
) -> Result(List(Message), PortError) {
  prepare_request.handle(prepare_request.Ports(prepare:, summarize:, record:))
}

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
  TurnBudgetExhausted(code: String)
  TurnRequestLimitReached
  TurnContextTooLarge
  TurnOutputLimitReached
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
    turn.BudgetExhausted(code) -> TurnBudgetExhausted(code)
    turn.Failed(turn.TooManyRequests) -> TurnRequestLimitReached
    turn.Failed(turn.ContextTooLarge) -> TurnContextTooLarge
    turn.Failed(turn.OutputLimitReached) -> TurnOutputLimitReached
    turn.Failed(turn.ModelUnavailable) -> TurnModelUnavailable
    turn.Failed(turn.ModelDenied(code)) -> TurnModelDenied(code)
    turn.JournalLost(error) -> TurnJournalLost(error)
  }
  TurnResult(end:, entries: result.entries)
}

/// `record` stores the whole list or nothing. Its number is that of the entries
/// before the list: the adapter builds its idempotency key from it.
pub fn turn_ports(
  complete complete: fn(ModelRequest) -> Result(Completion, PortError),
  record record: fn(Int, List(TurnEntry)) -> Result(Nil, PortError),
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
  reasoning: String,
  tool_calls: List(ToolCall),
  finish: Finish,
) -> Completion {
  turn.Completion(text:, reasoning:, tool_calls:, finish:)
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

/// Takes the text, the reasoning ("" means none) and the calls.
pub const assistant_message = ports.Assistant

/// Takes the id of the call and the content.
pub const tool_result_message = ports.ToolResult

pub fn read_message(
  message: Message,
  system system: fn(String) -> a,
  user user: fn(String) -> a,
  assistant assistant: fn(String, String, List(ToolCall)) -> a,
  tool_result tool_result: fn(String, String) -> a,
) -> a {
  case message {
    ports.System(text) -> system(text)
    ports.User(text) -> user(text)
    ports.Assistant(text, reasoning, calls) -> assistant(text, reasoning, calls)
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

// The base tools.

pub type SandboxOutput =
  sandbox.Output

pub type SandboxFailure =
  sandbox.Failure

pub const sandbox_outcome_unknown = turn.uncertain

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
