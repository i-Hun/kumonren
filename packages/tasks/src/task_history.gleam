//// What happened to a card, from the action log: codes and ids, never its text.

import audit
import audit_history
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks
import tasks/postgres as shared

/// `who` is a person id, `agent`, `hub`, `schedule` or `installation`. `at` is
/// in seconds since 1970. `detail` names the new assignee or priority, or what
/// the agent decided.
pub type Entry {
  Entry(change: String, who: String, at: Int, detail: Option(String))
}

/// The target of an entry about a card, also of one with a long id.
pub const target = shared.target

/// Changes that only the agent's tool makes without naming a person.
const of_the_agent = [
  "create", "edit", "priority", "assign", "link", "unlink", "agent_decision",
]

/// The oldest first. `agent_attempts` are the claims that the agent worked.
pub fn read(
  database: pog.Connection,
  board_id: String,
  task_id: String,
  agent_attempts: List(Int),
) -> Result(List(Entry), tasks.Refusal) {
  use found <- result.map(
    audit_history.read(
      database,
      target: shared.target(task_id),
      board: board_id,
    )
    |> result.map_error(failed),
  )
  list.filter_map(found, fn(recorded) {
    let #(audit.Action(actor:, name:, facts:, ..), at) = recorded
    let change = case name {
      "task." <> change -> change
      other -> other
    }
    let code = fn(fact) {
      case dict.get(facts, fact) {
        Ok(audit.Code(code)) -> Some(code)
        Ok(audit.Number(_)) | Error(Nil) -> None
      }
    }
    let by_agent = case dict.get(facts, "claim_no") {
      Ok(audit.Number(number)) -> list.contains(agent_attempts, number)
      Ok(audit.Code(_)) | Error(Nil) -> False
    }
    let who = case actor {
      audit.Person(id:) -> id
      audit.Installation -> "installation"
      audit.Anonymous -> "hub"
      audit.Engine ->
        case change {
          "scheduled_start" -> "schedule"
          "finish" | "block" if by_agent -> "agent"
          _ ->
            case list.contains(of_the_agent, change) {
              True -> "agent"
              False -> "hub"
            }
        }
    }
    let detail = case change {
      "assign" -> code("assignee")
      "priority" -> code("priority")
      "agent_decision" -> code("decision")
      _ -> None
    }
    // The order of a column is not a change of the card.
    case change {
      "reorder" -> Error(Nil)
      _ -> Ok(Entry(change:, who:, at:, detail:))
    }
  })
}

fn failed(failure: storage.Failure) -> tasks.Refusal {
  tasks.failure(failure)
}
