//// Who checks the result of a new card of the agent: one choice instead of a
//// plan and the markers in the text. It is written down as those are, so a card
//// made with them and one made with the choice behave the same.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/autonomy
import hub/task_evidence as evidence
import hub/team_board/plan_body
import hub/team_board/review_policy
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_goals
import tasks

pub type Check {
  /// The card is done when the agent is.
  Nobody
  Automatic(goal: task_goals.Goal)
  /// The line of the policy, as `review_policy` reads it.
  Agent(policy: String)
  Person(evidence: Bool)
}

pub fn field(next: fn(Option(Check)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field("check", None, decode.optional(check()), next)
}

const goal_fields = [
  "criterion", "check_command", "max_cycles", "budget_micro", "deadline",
]

const agent_fields = [
  "verifier", "reviewer", "checks", "max_attempts", "deadline", "budget_micro",
  "artifact", "repo", "pull", "head_sha",
]

/// A field of another option is refused, not ignored.
fn check() -> Decoder(Check) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  use by <- decode.field("by", decode.string)
  let only = fn(known, decoder) {
    let extra =
      list.filter(dict.keys(fields), fn(name) {
        !list.contains(["by", ..known], name)
      })
    case extra {
      [] -> decoder
      _ -> decode.failure(Nobody, "the fields of this check")
    }
  }
  case by {
    "nobody" -> only([], decode.success(Nobody))
    "automatic" -> only(goal_fields, decode.map(plan_body.goal(), Automatic))
    "agent" -> only(agent_fields, decode.map(policy(), Agent))
    "person" ->
      only(["evidence"], {
        use evidence <- decode.optional_field("evidence", False, decode.bool)
        decode.success(Person(evidence))
      })
    _ -> decode.failure(Nobody, "a check")
  }
}

/// `review_policy` judges the values and whether they fit together.
fn policy() -> Decoder(String) {
  use verifier <- optional("verifier", decode.string, json.string)
  use reviewer <- optional("reviewer", decode.string, json.string)
  use checks <- decode.field("checks", decode.list(decode.string))
  use attempts <- decode.field("max_attempts", decode.int)
  use deadline <- decode.field("deadline", decode.int)
  use budget <- decode.field("budget_micro", decode.int)
  use artifact <- optional("artifact", decode.string, json.string)
  use repo <- optional("repo", decode.string, json.string)
  use pull <- optional("pull", decode.int, json.int)
  use head <- optional("head_sha", decode.string, json.string)
  let class = case verifier, reviewer {
    [], _ -> []
    _, [] -> [#("work_class", json.string("result"))]
    _, _ -> [#("work_class", json.string("change"))]
  }
  [
    class,
    verifier,
    reviewer,
    [
      #("checks", json.array(checks, json.string)),
      #("max_attempts", json.int(attempts)),
      #("deadline", json.int(deadline)),
      #("budget_micro", json.int(budget)),
    ],
    artifact,
    repo,
    pull,
    head,
  ]
  |> list.flatten
  |> json.object
  |> json.to_string
  |> decode.success
}

fn optional(
  name: String,
  kind: Decoder(value),
  write: fn(value) -> json.Json,
  next: fn(List(#(String, json.Json))) -> Decoder(a),
) -> Decoder(a) {
  use value <- decode.optional_field(name, None, decode.optional(kind))
  next(case value {
    Some(value) -> [#(name, write(value))]
    None -> []
  })
}

/// Why an option cannot be chosen on this board, none if it can.
pub type Reason {
  /// The installation has a person accept every result of the agent.
  AcceptanceRequired
  OnlyOnTeamBoards
  NeedsFullAutonomy
}

pub type Choice {
  ByNobody
  ByAutomatic
  ByAgent
  ByPerson
}

pub const choices = [ByNobody, ByAutomatic, ByAgent, ByPerson]

pub fn unavailable(board: Board, choice: Choice) -> Option(Reason) {
  let accepted = autonomy.needs_acceptance(board.context.autonomy)
  case choice {
    ByNobody if accepted -> Some(AcceptanceRequired)
    ByAutomatic if board.owner != None -> Some(OnlyOnTeamBoards)
    ByAgent if accepted -> Some(NeedsFullAutonomy)
    ByNobody | ByAutomatic | ByAgent | ByPerson -> None
  }
}

/// What holds without a choice.
pub fn default(board: Board) -> Choice {
  case autonomy.needs_acceptance(board.context.autonomy) {
    True -> ByPerson
    False -> ByNobody
  }
}

/// The text and the plan that say the same as the choice.
pub fn written(
  board: Board,
  check: Option(Check),
  assignee: Option(String),
  body: String,
  plan: Option(Option(task_goals.Goal)),
) -> Result(#(String, Option(Option(task_goals.Goal))), Problem) {
  let refused = Error(shared.Refused(tasks.Invalid("check")))
  case check {
    None -> Ok(#(body, plan))
    Some(check) -> {
      let choice = case check {
        Nobody -> ByNobody
        Automatic(_) -> ByAutomatic
        Agent(_) -> ByAgent
        Person(_) -> ByPerson
      }
      use <- bool.guard(
        assignee != Some(shared.agent)
          || plan != None
          || evidence.required(body)
          || unavailable(board, choice) != None
          // The result of a personal card is accepted without evidence.
          || { check == Person(True) && board.owner != None },
        refused,
      )
      Ok(case check {
        Nobody | Person(False) -> #(body, None)
        Person(True) -> #("[evidence-required]\n" <> body, None)
        Automatic(goal) -> #(body, Some(Some(goal)))
        Agent(policy) -> #("[agent-review]\n" <> policy <> "\n" <> body, None)
      })
    }
  }
}

pub fn acceptance(
  board: Board,
  assignee: Option(String),
  check: Option(Check),
) -> task_assignments.Acceptance {
  case check {
    Some(Person(_)) -> task_assignments.needs_review
    Some(Nobody) | Some(Automatic(_)) | Some(Agent(_)) | None ->
      shared.acceptance(board, assignee)
  }
}

/// Another assignee and back does not lose the person who was chosen.
pub fn reassigned(
  board: Board,
  task_id: String,
  assignee: Option(String),
) -> Result(task_assignments.Acceptance, Problem) {
  let ordinary = shared.acceptance(board, assignee)
  use <- bool.guard(assignee != Some(shared.agent), Ok(ordinary))
  use chosen <- result.map(
    task_assignments.person_checks(
      board.context.database,
      shared.id(board),
      task_id,
    )
    |> shared.refusable,
  )
  use <- bool.guard(chosen, task_assignments.needs_review)
  ordinary
}

pub fn create(
  board: Board,
  person: String,
  task_id: String,
  check: Option(Check),
  reviewed: Option(review_policy.Reviewed),
  create: fn(tasks.Store) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, Problem) {
  case check {
    Some(Person(_)) ->
      task_assignments.with_person_check(
        board.context.database,
        person,
        shared.id(board),
        task_id,
        create,
      )
      |> shared.refusable
    Some(Nobody) | Some(Automatic(_)) | Some(Agent(_)) | None ->
      review_policy.create(board, person, task_id, reviewed, create)
  }
}

/// The choice as a part of the digest of a request.
pub fn digested(check: Check) -> json.Json {
  case check {
    Nobody -> [json.string("nobody")]
    Person(evidence) -> [json.string("person"), json.bool(evidence)]
    Agent(policy) -> [json.string("agent"), json.string(policy)]
    Automatic(goal) -> [json.string("automatic"), plan_body.digested(goal)]
  }
  |> json.preprocessed_array
}
