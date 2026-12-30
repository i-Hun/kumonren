//// Reconcile the one live change. No checkout reads, model arguments
//// or event fields. Effects go through the same held MCP plan as call_tools.

import agent_loop.{type ToolCall, type ToolReport}
import change_github.{
  type Pin, type Problem, Ambiguous, Incomplete, Mismatch, Refused, Waiting,
} as github
import change_observation.{type Target, Complete, More, Moved, Reader, Target} as observation
import engine/github_refusal
import engine/hub_client.{type Send, type Turn}
import engine/send_tool
import engine/sending
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string

const name = "task_change"

const description =
  "Refresh the pinned running task's GitHub pull request, Actions and feedback. Only the task's own conversation can request a plan to open it on its already published task branch. Never repeat a write yourself. Events only wake this readback. No arguments."

fn allowed(turn: Turn) -> Bool {
  turn.agent == None
  && turn.reports == []
  && turn.sandbox != None
  && list.contains(turn.tools, "call_tools")
  && list.contains(turn.tools, "call_tool")
}

pub fn offered(turn: Turn) -> List(agent_loop.TurnTool) {
  case allowed(turn) {
    True -> [agent_loop.recorded_tool(name, description, sending.object([]))]
    False -> []
  }
}

pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  use <- bool.lazy_guard(call.name != name, otherwise)
  let empty =
    json.parse(call.arguments, decode.dict(decode.string, decode.dynamic))
    == Ok(dict.new())
  use <- bool.guard(
    !allowed(turn) || !empty,
    agent_loop.errored(
      call.id,
      "error: task_change takes no input and requires personal MCP access",
    ),
  )
  case reconcile(Client(send, turn)) {
    Ok(text) -> agent_loop.returned(call.id, text)
    Error(problem) -> stopped(call.id, problem)
  }
}

fn stopped(id: String, problem: Problem) -> ToolReport {
  let stop = fn(why) {
    agent_loop.errored(
      id,
      "error: " <> why <> ". Stop; do not repeat any write.",
    )
  }
  case problem {
    github.Unpublished ->
      agent_loop.errored(
        id,
        "error: nothing to open yet. Publish your commits to the task branch of this card's repository, then call task_change again",
      )
    Waiting -> agent_loop.needs_human(id)
    github.InvalidPin -> stop("invalid operator pin")
    Refused -> stop("no authorized live task, approval or provider access")
    Incomplete -> stop("incomplete provider read")
    Mismatch -> stop("repository, branch, revision or pull request mismatch")
    Ambiguous -> stop("uncertain publication; inspect GitHub before proceeding")
    github.Moved -> stop("head changed during readback")
    github.Unanswered ->
      unopened(id, "GitHub did not answer, so nothing was opened")
    github.Rejected(status:) -> rejected(id, status)
    github.Unopened -> unopened(id, "nothing was opened in this attempt")
  }
}

/// The card goes back with this answer, and a later turn makes a new plan.
fn unopened(id: String, what: String) -> ToolReport {
  agent_loop.errored(
    id,
    "error: "
      <> what
      <> ". Do not ask the person and do not call task_change again; finish the answer now. A later attempt can open the pull request",
  )
}

/// A permanent refusal: a later attempt meets it again until its cause is gone.
fn rejected(id: String, status: Int) -> ToolReport {
  let next = case status {
    401 ->
      "The GitHub credential is missing or no longer valid. Tell the person that whoever runs the installation must renew it"
    404 ->
      "The repository, branch or commit was not found, or the credential has no access to it. Publish the commits to the task branch if you have not; otherwise tell the person to check the access to the repository"
    _ ->
      "GitHub does not accept the request, most often because the commit or branch is not there. Publish the commits to the task branch if you have not; otherwise tell the person what was refused"
  }
  agent_loop.errored(
    id,
    "error: GitHub refused the read (HTTP "
      <> int.to_string(status)
      <> "), so nothing was opened. "
      <> next,
  )
}

type Client {
  Client(send: Send, turn: Turn)
}

type Binding {
  Binding(
    task: String,
    operation: String,
    version: Int,
    state: String,
    owner: Bool,
    prefix: String,
    /// The heads to read before a standing change has its operation.
    reads: List(String),
  )
}

fn fresh() -> String {
  "observe-" <> bit_array.base16_encode(crypto.strong_random_bytes(16))
}

fn board(
  client: Client,
  fields: List(#(String, Json)),
) -> Result(Binding, Problem) {
  let decoder = {
    use task <- decode.field("task", decode.string)
    use operation <- decode.field("operation", decode.string)
    use version <- decode.field("version", decode.int)
    use state <- decode.field("state", decode.string)
    use owner <- decode.field("owner", decode.bool)
    use prefix <- decode.field("observation", decode.string)
    use reads <- decode.optional_field("reads", [], decode.list(decode.string))
    decode.success(Binding(
      task,
      operation,
      version,
      state,
      owner,
      prefix,
      reads,
    ))
  }
  hub_client.post(
    client.send,
    client.turn,
    "task-change",
    fresh(),
    fields,
    decoder,
  )
  |> result.replace_error(Refused)
}

fn save(
  client: Client,
  binding: Binding,
  state: String,
  proof: List(#(String, Json)),
) -> Result(Binding, Problem) {
  board(client, [
    #("task", json.string(binding.task)),
    #("version", json.int(binding.version)),
    #("state", json.string(state)),
    ..proof
  ])
}

fn request(
  client: Client,
  id: String,
  tool: String,
  arguments: String,
) -> send_tool.Answer {
  let call = agent_loop.tool_call(id, tool, arguments)
  send_tool.request(client.send, client.turn, call, whole: True)
}

fn read(client: Client, id: String, line: String) -> Result(String, Problem) {
  case request(client, id, "call_tool", line) {
    send_tool.Waiting -> Error(Waiting)
    send_tool.Done(content) -> observation.answer(content)
    send_tool.Ready(_) | send_tool.Showed(..) | send_tool.Failed(_) ->
      Error(Refused)
  }
}

/// A read before the pending record: nothing can have opened the pull request.
/// The hub ends a plan's line and a failed tool with the same kind of answer, so
/// only a tool's own error says that GitHub was the cause.
fn early(client: Client, id: String, line: String) -> Result(String, Problem) {
  case request(client, id, "call_tool", line) {
    send_tool.Waiting -> Error(Waiting)
    send_tool.Done(content) ->
      observation.answer(content)
      |> result.map_error(cause(content, _))
    send_tool.Ready(_) | send_tool.Showed(..) | send_tool.Failed(_) ->
      Error(github.Unopened)
  }
}

/// A failed check of the plan and a partial answer keep their `problem`.
fn cause(content: String, problem: Problem) -> Problem {
  let error = json.parse(content, decode.at(["error"], decode.string))
  let refused =
    string.starts_with(content, "not made: ")
    || string.starts_with(content, "not sent: ")
  case error {
    Ok("the check of the plan failed: " <> _) -> problem
    Ok(why) -> github_refusal.cause(why)
    Error(_) if refused -> github.Unopened
    Error(_) -> problem
  }
}

/// A plan may be resumed under its original ID. A provider observation must
/// not reuse an earlier MCP journal answer, even after approval or restart.
fn publish(
  client: Client,
  binding: Binding,
  pin: Pin,
) -> Result(Binding, Problem) {
  use <- bool.guard(!binding.owner, Error(Refused))
  let plan = github.plan(pin)
  let #(id, lines) = github.publication(binding.task, binding.operation, plan)
  use Nil <- result.try(case request(client, id, "call_tools", lines) {
    send_tool.Ready(True) -> Ok(Nil)
    send_tool.Waiting -> Error(Waiting)
    send_tool.Ready(False)
    | send_tool.Failed(_)
    | send_tool.Done(_)
    | send_tool.Showed(..) -> Error(Refused)
  })
  use repo <- result.try(early(client, id <> "/1", plan.repository))
  use Nil <- result.try(github.repository(pin, repo))
  use Nil <- result.try(commit(client, id <> "/2", plan.base, pin, pin.start))
  use Nil <- result.try(commit(client, id <> "/3", plan.head, pin, pin.head))
  use found <- result.try(early(client, id <> "/4", plan.lookup))
  use Nil <- result.try(github.absent(found))
  // Step results can be replayed from the plan journal after a crash. Do not
  // send on the strength of a replayed observation of either branch.
  use Nil <- result.try(public(client, pin))
  use Nil <- result.try(commit(client, fresh(), plan.base, pin, pin.start))
  use Nil <- result.try(commit(client, fresh(), plan.head, pin, pin.head))
  use current <- result.try(early(client, fresh(), plan.lookup))
  use Nil <- result.try(github.absent(current))
  // This CAS is the point of no return. The Hub checks the exact approved
  // list, task lease and owning session before it accepts the intent.
  let proof = [#("plan", json.string(id)), #("lines", json.string(lines))]
  use pending <- result.try(save(client, binding, "{\"pending\":true}", proof))
  // Never trust the create response for identity, even on apparent success.
  case request(client, id <> "/5", "call_tool", plan.create) {
    send_tool.Waiting -> Error(Waiting)
    send_tool.Failed(_)
    | send_tool.Done(_)
    | send_tool.Showed(..)
    | send_tool.Ready(_) -> Ok(pending)
  }
}

fn commit(
  client: Client,
  id: String,
  line: String,
  pin: Pin,
  sha: String,
) -> Result(Nil, Problem) {
  use text <- result.try(early(client, id, line))
  let decoder = {
    use actual <- decode.field("sha", decode.string)
    use link <- decode.field("html_url", decode.string)
    decode.success(
      actual == sha && link == github.url(pin) <> "/commit/" <> sha,
    )
  }
  use matches <- result.try(github.parse(text, decoder))
  case matches {
    True -> Ok(Nil)
    False -> Error(Mismatch)
  }
}

fn reconcile(client: Client) -> Result(String, Problem) {
  use binding <- result.try(board(client, []))
  use binding <- result.try(case binding.operation {
    "" -> complete(client, binding)
    _ -> Ok(binding)
  })
  use pin <- result.try(github.pin(binding.task, binding.operation))
  use binding <- result.try(case binding.state, pin.pull {
    "", 0 -> {
      use Nil <- result.try(public(client, pin))
      publish(client, binding, pin)
    }
    _, _ -> Ok(binding)
  })
  let target = Target(binding.task, binding.operation, pin, client.turn.id)
  use start <- result.try(observation.start(target, binding.state))
  observe(client, binding, target, start, [#("start", json.bool(True))])
}

/// The model supplies nothing: the hub names the reads, and takes the heads
/// from its own record of their answers.
fn complete(client: Client, binding: Binding) -> Result(Binding, Problem) {
  use <- bool.guard(!binding.owner, Error(Refused))
  case binding.reads {
    [base, head] -> {
      let base_call = fresh()
      let head_call = fresh()
      use _ <- result.try(early(client, base_call, base))
      use _ <- result.try(
        read(client, head_call, head) |> result.map_error(unpublished),
      )
      board(client, [
        #("task", json.string(binding.task)),
        #("base_call", json.string(base_call)),
        #("head_call", json.string(head_call)),
      ])
      |> result.replace_error(github.Unpublished)
    }
    _ -> Error(Refused)
  }
}

/// A missing branch answers with an error instead of a commit.
fn unpublished(problem: Problem) -> Problem {
  case problem {
    github.Incomplete -> github.Unpublished
    github.InvalidPin
    | github.Refused
    | github.Waiting
    | github.Mismatch
    | github.Ambiguous
    | github.Moved
    | github.Unpublished
    | github.Unanswered
    | github.Rejected(..)
    | github.Unopened -> problem
  }
}

fn public(client: Client, pin: Pin) -> Result(Nil, Problem) {
  use repo <- result.try(early(client, fresh(), github.search(pin)))
  github.repository(pin, repo)
}

fn observe(
  client: Client,
  binding: Binding,
  target: Target,
  progress: observation.Progress,
  fields: List(#(String, Json)),
) -> Result(String, Problem) {
  use saved <- result.try(save(client, binding, progress.state, fields))
  case progress {
    Complete(_) -> Ok(saved.state)
    Moved(_) -> Error(github.Moved)
    More(_, step) -> {
      use <- bool.guard(saved.prefix == "", Error(Refused))
      let fetch = fn(suffix, line) {
        read(client, saved.prefix <> suffix, line)
      }
      use next <- result.try(observation.next(
        target,
        saved.state,
        step,
        Reader(fetch, fn(error) { error }),
      ))
      observe(client, saved, target, next, [])
    }
  }
}
