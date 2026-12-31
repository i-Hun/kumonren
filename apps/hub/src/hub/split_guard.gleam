//// Whether a turn is the part of a split, and whether it may work
//// now. A person's later messages never bind an executor.

import delegation
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string

import hub/agent_powers
import hub/claimed_meter
import hub/context.{type Context, Context}
import hub/executor_turn
import hub/reply
import hub/stored_model
import sessions
import storage
import wisp.{type Response}

/// Nobody knows now.
pub type Unread {
  Unread
}

/// The split that the conversation of an executor works for.
pub fn split_of(
  context: Context,
  session_id: String,
) -> Result(Option(delegation.Split), Unread) {
  delegation.of_part(context.database, session_id) |> result.map_error(unread)
}

pub fn unread(failure: storage.Failure) -> Unread {
  log(failure)
  Unread
}

pub fn log(failure: storage.Failure) -> Nil {
  case failure {
    storage.Unavailable -> Nil
    storage.Constraint(detail) | storage.Defect(detail) ->
      wisp.log_error("delegation: " <> detail)
  }
}

pub fn current_turn(
  context: Context,
  part: delegation.Part,
) -> Result(Option(sessions.Turn), Unread) {
  executor_turn.read(context.database, part) |> result.map_error(unread)
}

fn entries(
  context: Context,
  session_id: String,
) -> Result(List(sessions.Entry), Unread) {
  case sessions.read_session(context.turns, session_id:) {
    Ok(entries) -> Ok(entries)
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Ok([])
        False -> {
          let what = string.inspect(refusal)
          wisp.log_warning("split: a session not read: " <> what)
          Error(Unread)
        }
      }
  }
}

/// The split of which this turn is a part.
pub fn part_of(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(delegation.Split), Unread) {
  read_part(context, session_id, turn_id) |> result.map_error(unread)
}

/// `part_of` for a caller that tells a defect from a lost database.
pub fn read_part(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(delegation.Split), storage.Failure) {
  use split <- result.try(delegation.of_part(context.database, session_id))
  belongs(context, split, session_id, turn_id)
}

/// `part_of` for a caller that has just read the split of the conversation.
pub fn bound(
  context: Context,
  split: Option(delegation.Split),
  session_id: String,
  turn_id: String,
) -> Result(Option(delegation.Split), Unread) {
  belongs(context, split, session_id, turn_id) |> result.map_error(unread)
}

fn belongs(
  context: Context,
  split: Option(delegation.Split),
  session_id: String,
  turn_id: String,
) -> Result(Option(delegation.Split), storage.Failure) {
  case split {
    None -> Ok(None)
    Some(split) -> {
      use bound <- result.map(executor_turn.belongs(
        context.database,
        split,
        session_id,
        turn_id,
      ))
      case bound {
        True -> Some(split)
        False -> None
      }
    }
  }
}

/// Only calls made before model selection need the lead's conversation.
pub fn lead_model(
  context: Context,
  split: delegation.Split,
) -> Result(Option(String), sessions.Refusal) {
  case split.lead_model {
    Some(_) -> Ok(split.lead_model)
    None -> stored_model.read(context.database, split.lead_session_id)
  }
}

/// The turn that split the work, with its state.
pub fn lead_turn(
  context: Context,
  split: delegation.Split,
) -> Result(Option(sessions.Turn), Unread) {
  use entries <- result.map(entries(context, split.lead_session_id))
  list.find_map(entries, fn(entry) {
    case entry.turn {
      Some(turn) if turn.turn_id == split.lead_turn_id -> Ok(turn)
      Some(_) | None -> Error(Nil)
    }
  })
  |> option.from_result
}

/// A part works only while the turn that split the work is live, the split is
/// open and its deadline has not passed.
pub fn may_work(
  context: Context,
  split: delegation.Split,
) -> Result(Bool, Unread) {
  case split.closed || split.expired {
    True -> Ok(False)
    False -> {
      use lead <- result.map(lead_turn(context, split))
      case lead {
        Some(turn) ->
          case turn.state {
            sessions.Running | sessions.Waiting -> True
            sessions.Stopping
            | sessions.Stopped
            | sessions.Done(..)
            | sessions.Failed(..) -> False
          }
        None -> False
      }
    }
  }
}

/// An executor starts and keeps nothing of its own, also that of a person. It
/// watches no video: those of the person are files of the lead's conversation.
pub fn for_executor(
  context: Context,
  session_id: String,
  turn_id: String,
  tools: List(String),
  personal_tools: List(String),
  next: fn(List(String), List(String), Bool) -> Response,
) -> Response {
  case part_of(context, session_id, turn_id) {
    Error(Unread) -> reply.problem("try_again", 503)
    Ok(None) -> next(tools, personal_tools, False)
    Ok(Some(_)) -> {
      let without = fn(tools, names) {
        list.filter(tools, fn(tool) { !list.contains(names, tool) })
      }
      next(
        [agent_powers.message_helper, ..without(tools, ["watch_video"])],
        [
          "skills_read_only",
          ..without(personal_tools, [
            "ask_agent",
            "schedule",
            "wake",
            "remember",
            "conversation_mode",
            "chat_message",
          ])
        ],
        True,
      )
    }
  }
}

/// The turn whose limits a paid request counts against, and how much of them it
/// may use.
pub type Allowance {
  Allowance(turn_id: String, limit_micro: Int, request_limit: Int)
}

/// The identity is stable. The headroom for this turn is not.
pub fn billed(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(String, Unread) {
  use #(_, root) <- result.map(
    ancestry(context, session_id, turn_id) |> result.map_error(unread),
  )
  root
}

/// A task conversation can have later ordinary turns. That exception applies
/// only to the starting turn, never to a lead named by a persisted edge.
pub fn ancestry(
  context: Context,
  session: String,
  turn: String,
) -> Result(#(List(delegation.Split), String), storage.Failure) {
  ancestors(context, session, turn, [], set.new())
}

fn ancestors(
  context: Context,
  session: String,
  turn: String,
  edges: List(delegation.Split),
  seen: set.Set(String),
) -> Result(#(List(delegation.Split), String), storage.Failure) {
  use <- bool.guard(
    set.contains(seen, turn),
    Error(storage.Defect("cyclic delegation ancestry")),
  )
  use edge <- result.try(delegation.of_part(context.database, session))
  use bound <- result.try(belongs(context, edge, session, turn))
  case bound {
    None if edge != None && edges != [] ->
      Error(storage.Defect("unbound delegation ancestor"))
    None -> Ok(#(list.reverse(edges), turn))
    Some(parent) ->
      ancestors(
        context,
        parent.lead_session_id,
        parent.lead_turn_id,
        [parent, ..edges],
        set.insert(seen, turn),
      )
  }
}

/// A cheaper executor still has to leave the lead enough for the answers
/// at the lead's price. Admission recomputes the room under the usage lock.
pub fn budget(selected: Context, lead: Context) -> Context {
  Context(
    ..selected,
    answer_route: lead.answer_route,
    meter: lead.meter,
    turn_limit_micro: int.min(lead.turn_limit_micro, selected.turn_limit_micro),
    turn_request_limit: int.min(
      lead.turn_request_limit,
      selected.turn_request_limit,
    ),
  )
}

/// For the status line only. Admission reads the current limits under lock.
pub fn allowance(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Allowance, Unread) {
  use lead <- result.try(billed(context, session_id, turn_id))
  use #(money, requests) <- result.map(
    claimed_meter.leave(context.database, turn_id, lead, context.answer_route)
    |> result.map_error(unread),
  )
  Allowance(
    turn_id: lead,
    limit_micro: int.max(0, context.turn_limit_micro - money),
    request_limit: int.max(0, context.turn_request_limit - requests),
  )
}
