//// What conversations are doing: whether they wait for their person, work or
//// failed, at which step, what they cost and whether there is news.
//// Whose conversations they are the caller knows: this checks no right.
////
//// A fixed number of queries, however many conversations there are.

import approval_batches
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/context.{type Context}
import hub/team_board/settle
import questions
import session_activity
import skill_hub
import storage
import turn_costs
import usage

/// The characters of a question that a step carries.
const question_limit = 200

pub type State {
  Waiting
  Working
  Failed
  Idle
}

pub type Step {
  Approval(tool: String)
  Question(text: String)
  Tool(tool: String)
  Model
  Paused
  Stopping
}

pub type Activity {
  Activity(
    agent: Option(String),
    state: State,
    step: Option(Step),
    cost: usage.TurnCost,
    unread: Bool,
  )
}

/// What the person has to know about a conversation, as the id that a seen mark
/// keeps: the turn that ended, or what a waiting turn asks. The list and the
/// read of one conversation take it from here.
pub fn news(
  phase: session_activity.Phase,
  turn_id: String,
  approval: Option(String),
  question: Option(String),
) -> Option(String) {
  case phase {
    session_activity.Done | session_activity.Failed -> Some(turn_id)
    session_activity.Waiting -> option.or(approval, question)
    session_activity.Running
    | session_activity.Stopping
    | session_activity.Stopped -> None
  }
}

/// What a waiting turn asks of its person.
pub type Ask {
  AsksApproval
  AsksQuestion
}

/// Of these turns that wait, the ones that wait for their person, with what
/// they ask, in two queries. An approval comes before a question.
pub fn asking(
  context: Context,
  waiting_turns: List(String),
) -> Result(Dict(String, Ask), storage.Failure) {
  use approvals <- result.try(approval_batches.open(
    context.database,
    waiting_turns,
  ))
  use questions <- result.map(questions.open_of(context.database, waiting_turns))
  let asked = dict.map_values(questions, fn(_, _) { AsksQuestion })
  dict.fold(approvals, asked, fn(asked, turn_id, _) {
    dict.insert(asked, turn_id, AsksApproval)
  })
}

/// What all of them are asked for at once.
type Facts {
  Facts(
    approvals: Dict(String, approval_batches.Open),
    questions: Dict(String, questions.Asked),
    tools: Dict(String, String),
    costs: Dict(String, usage.TurnCost),
    agents: Dict(String, skill_hub.ChosenAgent),
  )
}

/// Every one of these sessions, also one without a turn.
pub fn of(
  context: Context,
  session_ids: List(String),
) -> Result(Dict(String, Activity), storage.Failure) {
  let database = context.database
  use found <- result.try(session_activity.read(database, session_ids))
  let turns_in = fn(phases) {
    list.filter_map(found, fn(session) {
      case list.contains(phases, session.turn.phase) {
        True -> Ok(session.turn.turn_id)
        False -> Error(Nil)
      }
    })
  }
  let waiting = turns_in([session_activity.Waiting])
  use approvals <- result.try(approval_batches.open(database, waiting))
  use questions <- result.try(questions.open_of(database, waiting))
  use tools <- result.try(
    history.open_tools(database, turns_in([session_activity.Running]))
    |> result.map_error(history_failed),
  )
  let turn_ids = list.flat_map(found, fn(session) { session.turn_ids })
  use costs <- result.try(turn_costs.read(database, turn_ids))
  use agents <- result.map(
    skill_hub.chosen_agents(database, session_ids)
    |> result.map_error(fn(refusal) {
      storage.Defect("chosen agents: " <> string.inspect(refusal))
    }),
  )
  let facts = Facts(approvals:, questions:, tools:, costs:, agents:)
  let turned =
    list.map(found, fn(session) { #(session.session_id, session) })
    |> dict.from_list
  list.map(session_ids, fn(id) {
    #(id, activity(facts, id, dict.get(turned, id) |> option.from_result))
  })
  |> dict.from_list
}

fn activity(
  facts: Facts,
  session_id: String,
  session: Option(session_activity.Activity),
) -> Activity {
  let agent =
    dict.get(facts.agents, session_id)
    |> option.from_result
    |> option.map(fn(agent) { agent.scope <> "/" <> agent.name })
  case session {
    None -> Activity(agent, Idle, None, usage.TurnCost(0, 0), False)
    Some(session) -> {
      let session_activity.Turn(turn_id:, phase:) = session.turn
      let approval = dict.get(facts.approvals, turn_id) |> option.from_result
      let question = dict.get(facts.questions, turn_id) |> option.from_result
      let #(state, step) = case phase {
        session_activity.Waiting ->
          case approval, question {
            Some(open), _ -> #(Waiting, Some(Approval(open.tool)))
            None, Some(asked) -> #(
              Waiting,
              Some(Question(settle.clip(asked.text, question_limit))),
            )
            None, None -> #(Working, Some(Paused))
          }
        session_activity.Running ->
          case dict.get(facts.tools, turn_id) {
            Ok(tool) -> #(Working, Some(Tool(tool)))
            Error(Nil) -> #(Working, Some(Model))
          }
        session_activity.Stopping -> #(Working, Some(Stopping))
        session_activity.Failed -> #(Failed, None)
        session_activity.Done | session_activity.Stopped -> #(Idle, None)
      }
      let news =
        news(
          phase,
          turn_id,
          option.map(approval, fn(open) { open.request_id }),
          option.map(question, fn(asked) { asked.id }),
        )
      let unread = news != None && news != session.seen_mark
      Activity(agent, state, step, total(facts.costs, session.turn_ids), unread)
    }
  }
}

fn total(
  costs: Dict(String, usage.TurnCost),
  turn_ids: List(String),
) -> usage.TurnCost {
  use sum, turn_id <- list.fold(turn_ids, usage.TurnCost(0, 0))
  case dict.get(costs, turn_id) {
    Ok(cost) ->
      usage.TurnCost(
        sum.settled_micro + cost.settled_micro,
        sum.held_micro + cost.held_micro,
      )
    Error(Nil) -> sum
  }
}

fn history_failed(refusal: history.Refusal) -> storage.Failure {
  case refusal {
    history.TryAgain -> storage.Unavailable
    history.Failed(detail:) -> storage.Defect("history: " <> detail)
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
    | history.UnknownResult ->
      storage.Defect("history: " <> string.inspect(refusal))
  }
}

/// The fields that an entry of the list adds.
pub fn fields(activity: Activity) -> List(#(String, Json)) {
  let state = case activity.state {
    Waiting -> "waiting"
    Working -> "working"
    Failed -> "failed"
    Idle -> "idle"
  }
  [
    #("agent", json.nullable(activity.agent, json.string)),
    #("state", json.string(state)),
    #("step", json.nullable(activity.step, step_json)),
    #(
      "cost",
      json.object([
        #("settled_micro", json.int(activity.cost.settled_micro)),
        #("held_micro", json.int(activity.cost.held_micro)),
      ]),
    ),
    #("unread", json.bool(activity.unread)),
  ]
}

fn step_json(step: Step) -> Json {
  let #(kind, tool, text) = case step {
    Approval(tool:) -> #("approval", Some(tool), None)
    Question(text:) -> #("question", None, Some(text))
    Tool(tool:) -> #("tool", Some(tool), None)
    Model -> #("model", None, None)
    Paused -> #("paused", None, None)
    Stopping -> #("stopping", None, None)
  }
  json.object([
    #("kind", json.string(kind)),
    #("tool", json.nullable(tool, json.string)),
    #("text", json.nullable(text, json.string)),
  ])
}
