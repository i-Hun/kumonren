//// A run of a part card in a conversation of its own, as when its owner starts
//// it again, takes the written agent of the part: the text of the card is the
//// work of that agent, and what is withheld from it stays withheld.

import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/skills.{type Address}
import hub/team_board/shared.{type Board, type Problem}
import hub/written_agent
import skill_hub
import tasks

/// Gives the conversation of this run the agent before anything is sent there.
/// Without the agent there is no run and the claim ends. On the board of a team
/// the card is as it was. A personal card would start again, so it is blocked.
pub fn keep(
  board: Board,
  person_id: String,
  task_id: String,
  revision: Int,
  conversation: String,
) -> Result(Nil, Problem) {
  case choose(board, person_id, task_id, conversation) {
    Ok(Nil) -> Ok(Nil)
    Error(written_agent.Unknown) -> Error(shared.Refused(tasks.TryAgain))
    Error(written_agent.NotThere) -> {
      let board_id = shared.id(board)
      use _ <- result.try(
        case board.owner {
          None -> tasks.release(board.store, board_id, task_id, revision)
          Some(_) ->
            tasks.block_noticed(
              board.store,
              board_id,
              task_id,
              revision,
              tasks.NoAccess,
              "The agent that this part was given to is not available.",
              Some(tasks.HubNotice("agent_gone")),
            )
        }
        |> shared.refusable,
      )
      Error(shared.Refused(tasks.NotAllowed))
    }
  }
}

fn choose(
  board: Board,
  person_id: String,
  task_id: String,
  conversation: String,
) -> Result(Nil, written_agent.Stop) {
  let context = board.context
  use found <- result.try(of_part(board, task_id))
  case found {
    None -> Ok(Nil)
    Some(#(executor, address)) -> {
      use chosen <- result.try(by_the_split(context, executor, conversation))
      use <- bool.guard(chosen, Ok(Nil))
      let team = case board.owner {
        Some(_) -> None
        None -> Some("team/" <> board.team)
      }
      let wanted = address.scope <> "/" <> address.name
      use agent <- result.try(written_agent.may_choose(
        context,
        person_id,
        team,
        wanted,
      ))
      case
        skill_hub.choose_agent(
          context.database,
          conversation:,
          scope: agent.scope,
          name: agent.name,
        )
      {
        Ok(True) -> Ok(Nil)
        Ok(False) -> Error(written_agent.NotThere)
        Error(refusal) -> Error(written_agent.refused(refusal))
      }
    }
  }
}

/// The split chose the agent for the conversation of its executor, except when
/// that step failed after the card was made.
fn by_the_split(
  context: Context,
  executor: String,
  conversation: String,
) -> Result(Bool, written_agent.Stop) {
  use <- bool.guard(executor != conversation, Ok(False))
  skill_hub.chosen_agents(context.database, [conversation])
  |> result.map(dict.has_key(_, conversation))
  |> result.map_error(written_agent.refused)
}

/// The executor of a part card with a written agent, and that agent.
fn of_part(
  board: Board,
  task_id: String,
) -> Result(Option(#(String, Address)), written_agent.Stop) {
  let db = board.context.database
  let unread = fn(_) { written_agent.Unknown }
  use executor <- result.try(
    delegation.part_session(db, task_id) |> result.map_error(unread),
  )
  case executor {
    None -> Ok(None)
    Some(session_id) -> {
      use split <- result.map(
        delegation.of_part(db, session_id) |> result.map_error(unread),
      )
      use split <- option.then(split)
      use part <- option.then(
        list.find(split.parts, fn(part) { part.task_id == task_id })
        |> option.from_result,
      )
      written_agent.executor_address(part.agent, split.lead_agent)
      |> option.map(fn(address) { #(session_id, address) })
    }
  }
}
