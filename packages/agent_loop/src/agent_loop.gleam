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
import agent_loop/sandbox_tools/catalog
import agent_loop/sandbox_tools/handler as sandbox_handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/view_image
import agent_loop/tools
import agent_loop/wire
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}

pub type Task =
  domain.Task

pub type Message =
  ports.Message

pub type ToolCall =
  ports.ToolCall

/// Why a port gave no result: a refusal with a code, or an outcome that may be
/// unknown.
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

/// None when the outcome may be unknown.
pub fn denied_code(error: PortError) -> Option(String) {
  case error {
    ports.Denied(code:) -> Some(code)
    ports.Unavailable -> None
  }
}

pub const messages_json = wire.messages_json

pub fn tools_json(tools: List(TurnTool)) -> String {
  list.map(tools, fn(tool) {
    ports.Tool(tool.name, tool.description, tool.parameters)
  })
  |> wire.tools_json
}

/// The first messages of the turn.
pub const report_messages = prompt.messages

pub fn report_tool(task: Task) -> TurnTool {
  let ports.Tool(name:, description:, parameters:) = prompt.tool(task)
  shared_tool(name, description, parameters)
}

pub type InvalidReportRequest =
  compare_reports.InvalidRequest

/// What to tell the model.
pub const report_request_to_string = compare_reports.invalid_request_to_string

/// The report that a call of `report_tool` asks for.
pub const requested_report = compare_reports.requested

/// Checks the final text of the turn against its journal.
pub fn report_answer(
  task: Task,
  entries entries: List(TurnEntry),
  text text: String,
) -> Result(Answer, Refusal) {
  compare_reports.handle(task, calls.messages(entries), text)
}

pub const refusal_code = domain.refusal_code

pub const answer_json = wire.answer_json

pub type Prepared =
  prepare_request.Prepared

pub const ready = prepare_request.Ready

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

/// `entries` is the whole journal as far as it was recorded, with the entries
/// that `run_turn` got.
pub type TurnResult {
  TurnResult(end: TurnEnd, entries: List(TurnEntry))
}

/// Start or resume ONE turn, not a whole session: `request_limit` counts
/// every assistant answer in `entries`.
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

/// `record` appends entries and corrections atomically, keyed by prior count.
/// `finish_batches` delays steering until all calls of the reply are done.
pub fn turn_ports(
  complete complete: fn(ModelRequest) -> Result(Completion, PortError),
  record record: fn(Int, List(TurnEntry), List(#(Int, String))) ->
    Result(Nil, PortError),
  execute execute: fn(List(ToolCall)) -> List(ToolReport),
  control control: fn() -> Control,
  steering steering: fn() -> Result(List(#(Int, String)), PortError),
  finish_batches finish_batches: Bool,
) -> TurnPorts {
  turn.Ports(complete:, record:, execute:, control:, steering:, finish_batches:)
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

/// An exclusive tool whose calls are recorded by the one who serves them.
pub fn recorded_tool(
  name: String,
  description: String,
  parameters: json.Json,
) -> TurnTool {
  tools.Tool(name:, description:, parameters:, mode: tools.Recorded)
}

/// Each call in its own process; `stop` kills the unfinished ones.
pub const execute_in_processes = processes.execute

pub const shared = tools.Shared

pub const finish_reason = wire.finish_reason

pub const report_outcome = wire.report_outcome

/// Takes the text, the reasoning, the calls and the finish.
pub const completion = turn.Completion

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

pub const returned = tools.Returned

/// Takes the id of the call, the content and the name of the image.
pub const showed = tools.Showed

pub const errored = tools.Errored

pub const aborted = tools.Aborted

pub const needs_human = tools.NeedsHuman

pub const system_message = ports.System

pub const user_message = ports.User

/// Takes the text, the reasoning ("" means none) and the calls.
pub const assistant_message = ports.Assistant

/// Takes the id of the call, the content and the name of the image it shows.
pub const tool_result_message = ports.ToolResult

pub fn read_message(
  message: Message,
  system system: fn(String) -> a,
  user user: fn(String) -> a,
  assistant assistant: fn(String, String, List(ToolCall)) -> a,
  tool_result tool_result: fn(String, String, Option(String)) -> a,
) -> a {
  case message {
    ports.System(text) -> system(text)
    ports.User(text) -> user(text)
    ports.Assistant(text, reasoning, calls) -> assistant(text, reasoning, calls)
    ports.ToolResult(call_id, content, image) ->
      tool_result(call_id, content, image)
  }
}

pub const said = turn.Said

pub const dispatched = turn.Dispatched

pub const held = turn.Held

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

pub const sandbox_tools = sandbox_handler.tools

/// `run` runs the text of a command in the sandbox for so many seconds.
pub fn run_sandbox_tool(
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
  call: ToolCall,
) -> ToolReport {
  sandbox_handler.run(sandbox.Sandbox(run:), call)
}

/// For a model that sees images.
pub const view_image_tool = catalog.view_image

/// `keep` gives what the hub decided about the bytes: the type and the name of
/// the image, or a refusal, which the model reads behind the path.
pub fn run_view_image(
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
  keep: fn(BitArray) -> Result(#(String, String), refusal),
  refusal_to_string: fn(refusal) -> String,
  call: ToolCall,
) -> ToolReport {
  view_image.run(sandbox.Sandbox(run:), keep, refusal_to_string, call)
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

pub const sandbox_refused = sandbox.Refused
