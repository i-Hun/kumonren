//// Follow attempts, not the team budget: each origin owns one conversation.
//// Claim renewals can repeat that origin, and cycle one is also the opening.
//// Key the final set by turn so neither can charge the report twice.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import hub/context.{type Context}
import hub/team_board/judge
import hub/team_board/shared
import hub/team_outcomes
import rights
import storage
import task_assignments.{type Attempted}
import task_outcomes.{type Completion}
import turn_sessions

type Links(owner) {
  Links(
    openings: Dict(#(String, String), owner),
    cycles: Dict(#(String, Int), owner),
    turns: Dict(String, owner),
  )
}

/// Both gate openings belong to the same submission as the worker's turn.
pub fn add_gates(
  turns: Dict(String, owner),
  claim: Attempted,
  owner: owner,
) -> Dict(String, owner) {
  let turns = case claim.verification_turn {
    Some(turn) -> dict.insert(turns, turn, owner)
    None -> turns
  }
  case claim.review_turn {
    Some(turn) -> dict.insert(turns, turn, owner)
    None -> turns
  }
}

fn link(links: Links(String), task: Completion) -> Links(String) {
  let #(origins, turns) = {
    use state, claim <- list.fold([task.final, ..task.earlier], #(
      dict.new(),
      links.turns,
    ))
    case team_outcomes.worker(claim) {
      Some(shared.Agent(person, origin)) -> {
        let turns = add_gates(state.1, claim, person)
        #(dict.insert(state.0, origin, person), turns)
      }
      Some(shared.Person(_)) | None -> state
    }
  }
  let openings =
    dict.fold(origins, links.openings, fn(found, origin, person) {
      let name = shared.conversation_name(origin, task.task_id)
      dict.insert(found, #(person, name), person)
    })
  use found, cycle <- list.fold(task.cycles, Links(..links, openings:, turns:))
  case dict.get(origins, cycle.claim_no), cycle.turn_id, cycle.sequence {
    Ok(person), Some(turn), _ ->
      Links(..found, turns: add_cycle(found.turns, turn, person))
    Ok(person), None, Some(sequence) ->
      Links(
        ..found,
        cycles: dict.insert(found.cycles, #(cycle.session_id, sequence), person),
      )
    _, _, _ -> found
  }
}

fn add_cycle(
  turns: Dict(String, owner),
  turn: String,
  owner: owner,
) -> Dict(String, owner) {
  turns
  |> dict.insert(turn, owner)
  |> dict.insert(judge.usage_turn(turn), owner)
}

/// For a card, attribute each automated opening to its original revision
/// instead of the person used in the monthly report.
pub fn classic(
  context: Context,
  board: String,
  openings: Dict(#(String, String), Int),
) -> Result(Dict(String, Int), storage.Failure) {
  resolve(context, board, Links(openings, dict.new(), dict.new()))
}

/// A verdict keeps the turn id. A stopped cycle can have only the sequence of
/// its message. Classic attempts have just the board's opening request key.
fn resolve(
  context: Context,
  board: String,
  links: Links(owner),
) -> Result(Dict(String, owner), storage.Failure) {
  let names = dict.keys(links.openings) |> list.map(fn(pair) { pair.1 })
  use sessions <- result.try(rights.named_team_sessions(
    context.database,
    board,
    names,
  ))
  let owners =
    list.fold(sessions, dict.new(), fn(found, row) {
      let #(person, name, id) = row
      case dict.get(links.openings, #(person, name)) {
        Ok(owner) -> dict.insert(found, id, #(owner, name))
        Error(Nil) -> found
      }
    })
  let ids =
    dict.fold(links.cycles, dict.keys(owners), fn(ids, key, _) {
      [key.0, ..ids]
    })
  use messages <- result.map(turn_sessions.automated(context.database, ids))
  use turns, message <- list.fold(messages, links.turns)
  let #(id, sequence, key, turn) = message
  case dict.get(links.cycles, #(id, sequence)), dict.get(owners, id) {
    Ok(owner), _ -> add_cycle(turns, turn, owner)
    Error(Nil), Ok(#(owner, name)) if sequence == 1 && key == name ->
      dict.insert(turns, turn, owner)
    _, _ -> turns
  }
}

/// Held maximums are not charges. Even a visible accepted cohort may have
/// costs attributable to fewer than three different people.
pub fn mean(
  context: Context,
  board: String,
  tasks: List(Completion),
) -> Result(Option(Int), storage.Failure) {
  let links = list.fold(tasks, Links(dict.new(), dict.new(), dict.new()), link)
  use owners <- result.try(resolve(context, board, links))
  use costs <- result.map(context.turn_costs(dict.keys(owners)))
  let #(people, total) =
    list.fold(costs, #(set.new(), 0), fn(sum, pair) {
      let #(turn, cost) = pair
      case dict.get(owners, turn) {
        Ok(person) if cost.settled_micro > 0 -> #(
          set.insert(sum.0, person),
          sum.1 + cost.settled_micro,
        )
        _ -> sum
      }
    })
  case team_outcomes.visible(people) {
    True -> Some(total / list.length(tasks))
    False -> None
  }
}
