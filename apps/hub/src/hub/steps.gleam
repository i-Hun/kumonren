//// What the agent did in a turn, from the journal and the history. The journal
//// gives the order of model calls, document reads and approvals. The history
//// gives the tool calls of each reply.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/context.{type Context}
import hub/reply
import hub/written_agent
import model_routes
import sessions
import storage
import wisp.{type Response}

/// What became of a model request. `asked` is the model of the route, `model`
/// the one that answered.
pub type ModelOutcome {
  Answered(model: String)
  NoAnswerYet(asked: String)
  AnswerUnknown(asked: String)
  NotSent(asked: String)
  /// The provider surely billed nothing.
  Refused(asked: String)
}

/// What became of a tool call.
pub type ToolOutcome {
  Returned(content: String)
  /// The turn goes on and the call has started.
  StartedNoResult
  /// The turn goes on and nothing is recorded after the request.
  NoResultYet
  /// The call waits for a person and did nothing.
  Held
  /// It has started, so it may have run.
  OutcomeUnknown
  NoResult
}

/// One thing that the agent did, or that a person did for it.
pub type Step {
  /// `spare`: not the model of the turn, but one that may stand in for it.
  ModelCall(outcome: ModelOutcome, spare: Bool)
  ToolCall(name: String, arguments: String, outcome: ToolOutcome)
  DocumentRead(name: String)
  Approval(kind: ApprovalKind, tool: String, person: Option(String))
}

/// What happened to a question.
pub type ApprovalKind {
  Asked
  Approved
  Denied
  Used
  Cancelled
}

/// `models` are those that answered, each once. `agent` is the version of the
/// written agent that the turn took, as `scope/name:number`.
pub type Trace {
  Trace(agent: Option(String), models: List(String), steps: List(Step))
}

/// Whether more steps of a turn can come.
type Phase {
  Open
  Ended
}

/// One trace for every turn of these messages, by turn id.
pub fn read(
  context: Context,
  turns: List(sessions.Turn),
) -> Result(Dict(String, Trace), Response) {
  list.try_map(turns, fn(turn) {
    let phase = case turn.state {
      sessions.Running | sessions.Waiting | sessions.Stopping -> Open
      sessions.Stopped | sessions.Done(..) | sessions.Failed(..) -> Ended
    }
    use trace <- result.map(read_turn(context, turn.turn_id, phase))
    #(turn.turn_id, trace)
  })
  |> result.map(dict.from_list)
}

fn read_turn(
  context: Context,
  turn_id: String,
  phase: Phase,
) -> Result(Trace, Response) {
  // The history first: a result that appears meanwhile only shows up later.
  use recorded <- result.try(
    history.read_history(context.history, turn_id:)
    |> result.map_error(fn(refusal) {
      case refusal {
        history.TryAgain -> reply.problem("try_again", 503)
        history.InvalidTurnId
        | history.InvalidRequestKey
        | history.InvalidToolCall
        | history.EmptySummary
        | history.InvalidNumber
        | history.EventTooLarge(_)
        | history.EmptyText
        | history.NullCharacter
        | history.RequestKeyReused
        | history.CallsOpen
        | history.UnknownCall
        | history.CallStartedBefore
        | history.CallNotStarted
        | history.UnsafeCut
        | history.UnknownResult
        | history.Failed(_) ->
          reply.defect("history: " <> string.inspect(refusal))
      }
    }),
  )
  use journal <- result.try(
    audit.events(context.database, turn_id) |> result.map_error(not_read),
  )
  use late <- result.map(
    audit.late_events(context.database, turn_id) |> result.map_error(not_read),
  )
  let journal = list.map(journal, fn(item) { item.event })
  let money = list.append(journal, list.map(late, fn(item) { item.event }))
  let answered =
    list.map(money, fn(event) {
      case event.kind {
        "usage.settled" -> {
          use id <- option.then(code(event, "request_id"))
          use model <- option.map(code(event, "model_actual"))
          #(id, model)
        }
        _ -> None
      }
    })
    |> option.values
  let returned =
    list.map(money, fn(event) {
      case event.kind {
        "usage.released" | "usage.refused" -> {
          use id <- option.map(code(event, "request_id"))
          #(id, event.kind)
        }
        _ -> None
      }
    })
    |> option.values
  let outcome = fn(id, asked) {
    case list.key_find(answered, id), list.key_find(returned, id) {
      Ok(model), _ -> Answered(model)
      Error(Nil), Ok("usage.refused") -> Refused(asked)
      Error(Nil), Ok(_) -> NotSent(asked)
      Error(Nil), Error(Nil) ->
        case phase {
          Open -> NoAnswerYet(asked)
          Ended -> AnswerUnknown(asked)
        }
    }
  }
  Trace(
    agent: agent_version(journal),
    models: list.unique(list.map(answered, fn(pair) { pair.1 })),
    steps: merge(journal, replies(recorded, phase), outcome, []),
  )
}

fn agent_version(journal: List(audit.Event)) -> Option(String) {
  list.find_map(journal, fn(event) {
    use <- bool.guard(event.kind != written_agent.kind, Error(Nil))
    use scope <- result.try(option.to_result(code(event, "scope"), Nil))
    use name <- result.try(option.to_result(code(event, "name"), Nil))
    case dict.get(event.facts, "version") {
      Ok(audit.Number(version)) ->
        Ok(scope <> "/" <> name <> ":" <> int.to_string(version))
      Ok(audit.Code(_)) | Error(Nil) -> Error(Nil)
    }
  })
  |> option.from_result
}

fn not_read(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("journal: " <> name)
    storage.Defect(detail:) -> reply.defect("journal: " <> detail)
  }
}

/// A fact that is an identifier or a code.
pub fn code(event: audit.Event, name: String) -> Option(String) {
  case dict.get(event.facts, name) {
    Ok(audit.Code(value)) -> Some(value)
    Ok(audit.Number(_)) | Error(Nil) -> None
  }
}

/// The tool calls of each reply of the model, by the number of the reply.
fn replies(
  recorded: List(history.Recorded),
  phase: Phase,
) -> List(#(Int, List(Step))) {
  list.map(recorded, fn(item) { item.event })
  |> numbered(phase, 1, [])
}

fn numbered(
  events: List(history.Event),
  phase: Phase,
  number: Int,
  done: List(#(Int, List(Step))),
) -> List(#(Int, List(Step))) {
  case events {
    [] -> list.reverse(done)
    [history.Said(history.ModelReply(tool_calls:, ..)), ..rest] -> {
      let steps =
        list.map(tool_calls, fn(call) {
          ToolCall(
            call.name,
            call.arguments,
            tool_outcome(rest, call.id, phase),
          )
        })
      numbered(rest, phase, number + 1, [#(number, steps), ..done])
    }
    [_, ..rest] -> numbered(rest, phase, number, done)
  }
}

/// What the events after a reply say about one of its calls.
fn tool_outcome(
  after: List(history.Event),
  id: String,
  phase: Phase,
) -> ToolOutcome {
  let mark =
    list.fold_until(after, NoResultYet, fn(mark, event) {
      case event {
        history.Said(history.ModelReply(..)) -> list.Stop(mark)
        history.Said(history.ToolResult(call_id:, content:, ..))
          if call_id == id
        -> list.Stop(Returned(content))
        history.CallStarted(call_id:) if call_id == id ->
          list.Continue(StartedNoResult)
        history.CallHeld(call_id:) if call_id == id -> list.Continue(Held)
        history.Said(history.System(_))
        | history.Said(history.User(_))
        | history.Said(history.ToolResult(..))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> list.Continue(mark)
      }
    })
  use <- bool.guard(phase == Open, mark)
  case mark {
    StartedNoResult -> OutcomeUnknown
    NoResultYet -> NoResult
    Returned(_) | Held | OutcomeUnknown | NoResult -> mark
  }
}

/// The request number in `TURN/model-N` or in a later attempt `TURN/model-N/K`.
pub fn reply_number(request_id: String) -> Option(Int) {
  case string.split(request_id, "/") {
    [_, "model-" <> number, ..] -> option.from_result(int.parse(number))
    _ -> None
  }
}

/// The calls of reply N follow the last attempt of model request N. A reply
/// without a request in the journal keeps its place by its number.
fn merge(
  journal: List(audit.Event),
  replies: List(#(Int, List(Step))),
  outcome: fn(String, String) -> ModelOutcome,
  done: List(Step),
) -> List(Step) {
  case journal {
    [] -> list.append(done, list.flat_map(replies, fn(reply) { reply.1 }))
    [event, ..rest] ->
      case event.kind {
        "usage.reserved" -> {
          let id = option.unwrap(code(event, "request_id"), "")
          let asked = option.unwrap(code(event, "route"), "unknown model")
          let spare = option.is_some(model_routes.backup_of(id))
          let call = ModelCall(outcome(id, asked), spare:)
          let #(before, own, later) = case reply_number(id) {
            None -> #([], [], replies)
            Some(number) -> {
              let #(before, later) =
                list.split_while(replies, fn(reply) { reply.0 < number })
              case later {
                [#(found, steps), ..after] if found == number ->
                  case asked_again(rest, number) {
                    True -> #(before, [], later)
                    False -> #(before, steps, after)
                  }
                _ -> #(before, [], later)
              }
            }
          }
          let before = list.flat_map(before, fn(reply) { reply.1 })
          let done = list.flatten([done, before, [call], own])
          merge(rest, later, outcome, done)
        }
        _ -> merge(rest, replies, outcome, list.append(done, other_step(event)))
      }
  }
}

fn asked_again(journal: List(audit.Event), number: Int) -> Bool {
  list.any(journal, fn(event) {
    event.kind == "usage.reserved"
    && option.then(code(event, "request_id"), reply_number) == Some(number)
  })
}

fn other_step(event: audit.Event) -> List(Step) {
  let approval = fn(kind) {
    let tool = option.unwrap(code(event, "tool"), "unknown tool")
    [Approval(kind, tool, code(event, "person"))]
  }
  case event.kind {
    "tool.read" -> [
      DocumentRead(option.unwrap(code(event, "document"), "unknown document")),
    ]
    "approval.requested" -> approval(Asked)
    "approval.approved" -> approval(Approved)
    "approval.denied" -> approval(Denied)
    "approval.used" -> approval(Used)
    "approval.cancelled" -> approval(Cancelled)
    _ -> []
  }
}
