//// A task belongs to the worker of its final, finished claim. Only a protected
//// summary crosses this boundary. No task or person is a dimension of a report.

import api_keys
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import hub/team_board/shared
import storage
import task_assignments
import task_outcomes.{type Completion}

pub type Month {
  Month(
    agent_done: Option(Int),
    accepted: Option(Accepted),
    human: Option(Human),
  )
}

pub type Accepted {
  Accepted(
    count: Int,
    first_pass_share: Float,
    send_backs: Int,
    mean_seconds: Int,
    mean_cost_micro: Option(Int),
  )
}

pub type Human {
  Human(count: Int, mean_seconds: Int)
}

pub fn visible(people: Set(String)) -> Bool {
  set.size(people) >= 3
}

type Group {
  Group(people: Set(String), count: Int, seconds: Int)
}

fn add(group: Group, person: String, task: Completion) -> Group {
  Group(
    set.insert(group.people, person),
    group.count + 1,
    group.seconds + task.seconds,
  )
}

type Totals {
  Totals(
    agent: Group,
    human: Group,
    accepted: Group,
    first: Int,
    backs: Int,
    reviewed: List(Completion),
  )
}

/// A service key and the importer are not people. Board starts store the
/// authenticated principal, not the assignee or whoever reviewed the work.
pub fn worker(attempt: task_assignments.Attempted) -> Option(shared.Worker) {
  let who = shared.worker(attempt)
  let person = case who {
    shared.Agent(person:, ..) -> person
    shared.Person(id:) -> id
  }
  case attempt.worker_id, person, api_keys.key_of_principal(person) {
    _, "", _ | _, "import", _ -> None
    "agent/" <> _, _, Error(_) | "person/" <> _, _, Error(_) -> Some(who)
    _, _, _ -> None
  }
}

fn include(total: Totals, task: Completion) -> Totals {
  case worker(task.final) {
    None -> total
    Some(shared.Person(id)) ->
      Totals(..total, human: add(total.human, id, task))
    Some(shared.Agent(person, _)) -> {
      let agent = add(total.agent, person, task)
      case task.final.answer == Some(task_assignments.Accepted) {
        False -> Totals(..total, agent:)
        True -> {
          let backs =
            list.count(task.earlier, fn(claim) {
              claim.answer == Some(task_assignments.SentBack)
            })
          Totals(
            ..total,
            agent:,
            accepted: add(total.accepted, person, task),
            first: case backs {
              0 -> total.first + 1
              _ -> total.first
            },
            backs: total.backs + backs,
            reviewed: [task, ..total.reviewed],
          )
        }
      }
    }
  }
}

pub fn summarise(
  tasks: List(Completion),
  cost: fn(List(Completion)) -> Result(Option(Int), storage.Failure),
) -> Result(Month, storage.Failure) {
  let empty = Group(set.new(), 0, 0)
  let total = list.fold(tasks, Totals(empty, empty, empty, 0, 0, []), include)
  let human = case visible(total.human.people) {
    True ->
      Some(Human(total.human.count, total.human.seconds / total.human.count))
    False -> None
  }
  let done = case visible(total.agent.people) {
    True -> Some(total.agent.count)
    False -> None
  }
  let count = total.accepted.count
  case visible(total.accepted.people) {
    False -> Ok(Month(done, None, human))
    True -> {
      use mean_cost <- result.map(cost(total.reviewed))
      let accepted =
        Accepted(
          count,
          int.to_float(total.first) /. int.to_float(count),
          total.backs,
          total.accepted.seconds / count,
          mean_cost,
        )
      Month(done, Some(accepted), human)
    }
  }
}
