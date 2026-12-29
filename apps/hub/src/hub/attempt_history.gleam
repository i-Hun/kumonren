//// A claim keeps its model. Only work attributable to the card has a price.

import delegation
import files
import gleam/bool
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/file_api
import hub/outcome_cost
import hub/task_delivery
import hub/team_board/shared.{type Board}
import task_assignments.{type Attempted}
import task_goals
import task_personal
import tasks

pub fn fields(attempt: Attempted, cost: Option(Int)) -> List(#(String, Json)) {
  [
    #("revision", json.int(attempt.claim_no)),
    #("model", json.nullable(attempt.model, json.string)),
    #("cost_micro", json.nullable(cost, json.int)),
  ]
}

/// A personal turn may work on several tasks alongside the conversation.
/// Neither its bill nor its session id belongs in any one task's history.
pub fn personal(
  context: Context,
  board_id: String,
  task_id: String,
) -> Result(Json, tasks.Refusal) {
  use attempts <- result.map(task_assignments.attempts(
    context.tasks,
    board_id,
    task_id,
  ))
  json.array(attempts, fn(row) { json.object(fields(row, None)) })
}

/// A personal card owns only the files sent by the exact opening turn, not
/// uploads or later private messages in that conversation.
pub fn result_files(
  board: Board,
  task_id: String,
  attempts: List(Attempted),
) -> Result(Dict(Int, Json), tasks.Refusal) {
  use <- bool.guard(board.owner == None, Ok(dict.new()))
  use found, attempt <- list.try_fold(attempts, dict.new())
  case shared.worker(attempt) {
    shared.Agent(person, origin)
      if Some(person) == board.owner && origin == attempt.claim_no
    -> {
      use bound <- result.try(task_personal.opening(
        board.context.database,
        shared.id(board),
        task_id,
        origin,
      ))
      case bound {
        task_personal.Unsent | task_personal.Erased -> Ok(found)
        task_personal.Bound(session, turn) -> {
          use all <- result.map(
            files.list(board.context.database, session)
            |> result.map_error(fn(reason) {
              case reason {
                files.TryAgain -> tasks.TryAgain
                files.Failed(detail) -> tasks.Failed(detail)
                files.InvalidName
                | files.Empty
                | files.TooLarge
                | files.NoRoom -> tasks.Failed("invalid stored file")
              }
            }),
          )
          let name = shared.conversation_name(origin, task_id)
          let output = list.filter(all, fn(file) { file.turn_id == Some(turn) })
          dict.insert(
            found,
            origin,
            json.array(output, fn(file) {
              json.object([
                #("conversation", json.string(name)),
                ..file_api.fields(file)
              ])
            }),
          )
        }
      }
    }
    shared.Agent(..) | shared.Person(..) -> Ok(found)
  }
}

fn personal_turns(
  board: Board,
  task_id: String,
  openings: Dict(#(String, String), Int),
) -> Result(Dict(String, Int), tasks.Refusal) {
  use turns, pair <- list.try_fold(dict.to_list(openings), dict.new())
  let #(#(person, _), revision) = pair
  use <- bool.guard(Some(person) != board.owner, Ok(turns))
  use bound <- result.map(task_personal.opening(
    board.context.database,
    shared.id(board),
    task_id,
    revision,
  ))
  case bound {
    task_personal.Bound(_, turn) -> dict.insert(turns, turn, revision)
    task_personal.Unsent | task_personal.Erased -> turns
  }
}

/// Cycle one already includes the opening. A lease recovered for the same
/// conversation adds no turn: show the charge only on the original claim.
pub fn costs(
  board: Board,
  task_id: String,
  attempts: List(Attempted),
  cycles: List(#(task_goals.Cycle, Int, Option(String))),
) -> Result(Dict(Int, Int), tasks.Refusal) {
  let #(goals, cycle_turns) =
    list.fold(cycles, #(dict.new(), dict.new()), fn(state, pair) {
      let #(cycle, cost, turn) = pair
      let origin = cycle.key.claim_no
      let before = dict.get(state.0, origin) |> result.unwrap(0)
      let turns = case turn {
        Some(id) -> dict.insert(state.1, id, origin)
        None -> state.1
      }
      #(dict.insert(state.0, origin, before + cost), turns)
    })
  let #(openings, reviews) = {
    use state, attempt <- list.fold(attempts, #(dict.new(), dict.new()))
    case shared.worker(attempt) {
      shared.Person(..) -> state
      shared.Agent(person, origin) -> {
        let reviews = outcome_cost.add_gates(state.1, attempt, origin)
        let openings = case
          origin == attempt.claim_no && !dict.has_key(goals, origin)
        {
          True -> {
            let name = shared.conversation_name(origin, task_id)
            dict.insert(state.0, #(person, name), origin)
          }
          False -> state.0
        }
        #(openings, reviews)
      }
    }
  }
  use <- bool.guard(
    dict.is_empty(openings) && dict.is_empty(goals) && dict.is_empty(reviews),
    Ok(goals),
  )
  use turns <- result.try(case dict.is_empty(openings) {
    True -> Ok(reviews)
    False if board.owner != None ->
      personal_turns(board, task_id, openings)
      |> result.map(dict.merge(_, reviews))
    False ->
      outcome_cost.classic(board.context, shared.id(board), openings)
      |> result.map(dict.merge(_, reviews))
      |> result.map_error(task_delivery.failed)
  })
  use charged <- result.try(
    board.context.turn_costs(dict.keys(turns))
    |> result.map_error(task_delivery.failed),
  )
  let prices = dict.from_list(charged)
  let totals =
    dict.fold(turns, goals, fn(totals, turn, origin) {
      let price = case dict.get(prices, turn) {
        Ok(cost) -> cost.settled_micro + cost.held_micro
        Error(Nil) -> 0
      }
      let previous = dict.get(totals, origin) |> result.unwrap(0)
      dict.insert(totals, origin, previous + price)
    })
  // Read the split after the charges. A shared payer total is neither the
  // lead's own cost nor evidence that an executor worked for free.
  let origins = dict.merge(turns, cycle_turns)
  use #(part, leads) <- result.map(
    delegation.shared_bills(board.context.database, task_id, dict.keys(origins))
    |> result.map_error(task_delivery.failed),
  )
  let own = case part {
    True -> dict.delete(totals, 1)
    False -> totals
  }
  use own, lead <- list.fold(leads, own)
  case dict.get(origins, lead) {
    Ok(origin) -> dict.delete(own, origin)
    Error(Nil) -> own
  }
}
