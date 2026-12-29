//// A plan is one request. A retry reads the same cards without applying the
//// original choices again, even if the cards have already started.

import audit
import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_model
import hub/card_priority
import hub/context.{type Context}
import hub/task_evidence as evidence
import hub/team_board/action
import hub/team_board/card_request.{type New, New}
import hub/team_board/plan_body
import hub/team_board/planning
import hub/team_board/result_check
import hub/team_board/review_policy
import hub/team_board/shared.{type Board, type Problem}
import rights
import storage
import task_assignments
import task_goals
import task_models
import task_priority.{type Priority}
import tasks

/// Use a stable representation of the decoded request rather than JSON key
/// order, database ids, current defaults or any mutable state of a card.
fn fingerprint(card: New) -> json.Json {
  // A request without a priority keeps the digest it had before them.
  let priority = case card.priority {
    None | Some("normal") -> []
    Some(word) -> [json.string(word)]
  }
  [
    json.string(card.title),
    json.string(card.body),
    json.nullable(card.assignee, json.string),
    json.array(card.waits_for, json.string),
    json.nullable(card.model, json.string),
    case card.plan {
      None -> json.null()
      Some(None) -> json.string("classic")
      Some(Some(goal)) -> plan_body.digested(goal)
    },
  ]
  |> list.append(priority)
  |> list.append(option.values([option.map(card.start_at, json.int)]))
  |> list.append(option.values([option.map(card.check, result_check.digested)]))
  |> json.preprocessed_array
}

pub fn batch(
  context: Context,
  person: String,
  team: String,
  key: String,
  model: Option(String),
  cards: List(New),
) -> Result(#(tasks.Outcome, List(tasks.Task)), Problem) {
  use <- bool.guard(
    cards == [] || list.length(cards) > 50,
    Error(shared.Refused(tasks.Invalid("cards"))),
  )
  let board_id = "team/" <> team
  let key = shared.digest([board_id, person, key])
  let digest =
    shared.digest([
      json.to_string(json.nullable(model, json.string)),
      json.to_string(json.array(cards, fingerprint)),
    ])
  use tx <- storage.transaction(context.database, fn(error) {
    shared.Refused(tasks.failure(error))
  })
  use outcome <- result.try(
    task_models.plan(tx, board_id, key, digest) |> shared.refusable,
  )
  // All checks use the transaction connection, including membership for
  // named assignees. There is no second pool checkout under the board lock.
  let conversations =
    context.Conversations(..context.conversations, may_use: fn(id, scope) {
      rights.check(rights.in_transaction(tx), id, rights.Use, scope)
    })
  let board =
    shared.Board(
      context: context.Context(..context, database: tx, conversations:),
      team:,
      store: tasks.postgres_recorded(tx, audit.Person(person)),
      owner: None,
    )
  use _ <- result.try(case outcome {
    tasks.Applied -> card_model.validate(context, model) |> shared.refusable
    tasks.Repeated -> Ok(Nil)
  })
  let numbered =
    list.index_map(cards, fn(card, i) {
      #("task-" <> shared.digest(["plan", key, int.to_string(i)]), card)
    })
  use found <- result.map(
    list.try_map(numbered, fn(item) {
      let #(id, card) = item
      use _ <- result.try(case outcome {
        tasks.Applied ->
          add(
            board,
            person,
            id,
            New(..card, model: option.or(card.model, model)),
          )
        tasks.Repeated -> Ok(tasks.Repeated)
      })
      shared.get(board, id)
    }),
  )
  #(outcome, found)
}

/// A repeat finds its task also when the assignee has left the team or was
/// changed since.
pub fn add(
  board: Board,
  person: String,
  task_id: String,
  wanted: New,
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    string.trim(wanted.title) == "",
    Error(shared.Refused(tasks.Invalid("title"))),
  )
  use priority <- result.try(
    card_priority.or_normal(wanted.priority) |> shared.refusable,
  )
  use #(body, plan) <- result.try(result_check.written(
    board,
    wanted.check,
    wanted.assignee,
    wanted.body,
    wanted.plan,
  ))
  let wanted = New(..wanted, body:, plan:)
  use _ <- result.try(case wanted.start_at {
    Some(at) ->
      planning.may_wait(board, wanted.assignee, option.flatten(wanted.plan), at)
    None -> Ok(Nil)
  })
  case board.owner, wanted.start_at {
    None, None -> team_card(board, person, task_id, wanted, priority)
    Some(_), None -> personal(board, person, task_id, wanted, priority)
    None, Some(at) -> {
      use outcome <- result.try(team_card(
        board,
        person,
        task_id,
        wanted,
        priority,
      ))
      planning.wait(board, person, task_id, at) |> result.replace(outcome)
    }
    // The dispatcher must not see the card before its time is written.
    Some(_), Some(at) -> {
      use tx <- storage.transaction(board.context.database, fn(error) {
        shared.Refused(tasks.failure(error))
      })
      let board =
        shared.Board(
          ..board,
          context: context.Context(..board.context, database: tx),
          store: tasks.postgres_recorded(tx, audit.Person(person)),
        )
      use outcome <- result.try(personal(
        board,
        person,
        task_id,
        wanted,
        priority,
      ))
      planning.wait(board, person, task_id, at) |> result.replace(outcome)
    }
  }
}

fn personal(
  board: Board,
  person: String,
  task_id: String,
  wanted: New,
  priority: Priority,
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    wanted.plan != None,
    Error(shared.Refused(tasks.Invalid("plan"))),
  )
  use _ <- result.try(action.check_assignee(board, wanted.assignee))
  let create = fn(acceptance) {
    fn(store) {
      tasks.create_card(
        store,
        shared.id(board),
        task_id,
        wanted.title,
        wanted.body,
        acceptance,
        wanted.waits_for,
        wanted.assignee,
        wanted.model,
        None,
        priority,
      )
    }
  }
  let ordinary = result_check.acceptance(board, wanted.assignee, wanted.check)
  let replay = fn(acceptance, reason) {
    // Only a replay may retain a retired model, an expired policy or legacy
    // review text.
    use tx <- storage.transaction(board.context.database, tasks.failure)
    use outcome <- result.try(create(acceptance)(tasks.postgres(tx)))
    case outcome {
      tasks.Applied -> Error(reason)
      tasks.Repeated -> Ok(outcome)
    }
  }
  use <- bool.lazy_guard(evidence.automatic(wanted.body), fn() {
    let acceptance = task_assignments.needs_review
    let valid = {
      use reviewed <- result.try(review_policy.validate(
        board,
        person,
        wanted.assignee,
        wanted.body,
        acceptance,
      ))
      use _ <- result.try(
        evidence.check_criteria(wanted.body, False) |> shared.refusable,
      )
      card_model.validate(board.context, wanted.model)
      |> shared.refusable
      |> result.replace(reviewed)
    }
    case valid {
      Ok(reviewed) ->
        review_policy.create(
          board,
          person,
          task_id,
          reviewed,
          create(acceptance),
        )
      Error(shared.Refused(reason)) ->
        replay(acceptance, reason) |> shared.refusable
      Error(shared.Turn(_) as p)
      | Error(shared.Members(_) as p)
      | Error(shared.NotAssignee as p)
      | Error(shared.NoSandbox as p)
      | Error(shared.ModelChanged as p)
      | Error(shared.ConversationUsed as p) -> Error(p)
    }
  })
  let valid = case evidence.required(wanted.body) {
    True -> Error(tasks.Invalid("agent_review"))
    False -> card_model.validate(board.context, wanted.model)
  }
  case valid {
    Ok(Nil) ->
      result_check.create(
        board,
        person,
        task_id,
        wanted.check,
        None,
        create(ordinary),
      )
    Error(reason) -> replay(ordinary, reason) |> shared.refusable
  }
}

fn team_card(
  board: Board,
  person: String,
  task_id: String,
  wanted: New,
  priority: Priority,
) -> Result(tasks.Outcome, Problem) {
  use _ <- result.try(case wanted.plan {
    None -> Ok(Nil)
    Some(goal) -> {
      use <- bool.guard(
        wanted.assignee != Some(shared.agent),
        Error(shared.Refused(tasks.Invalid("plan"))),
      )
      case goal {
        Some(goal) -> task_goals.check_goal(goal) |> shared.refusable
        None -> Ok(Nil)
      }
    }
  })
  let automatic = evidence.automatic(wanted.body)
  let ordinary = result_check.acceptance(board, wanted.assignee, wanted.check)
  use #(acceptance, reviewed) <- result.try(case shared.get(board, task_id) {
    Ok(task) -> {
      // An old prefix without stored opt-in must not enable a reviewer.
      case task.agent_review || evidence.required_for(task.body, False) {
        True -> Ok(#(task_assignments.needs_review, None))
        False -> Ok(#(ordinary, None))
      }
    }
    Error(problem) -> {
      use <- bool.guard(
        problem != shared.Refused(tasks.UnknownTask),
        Error(problem),
      )
      use _ <- result.try(
        card_model.validate(board.context, wanted.model) |> shared.refusable,
      )
      let acceptance = case automatic {
        True -> task_assignments.needs_review
        False -> ordinary
      }
      use reviewed <- result.try(review_policy.validate(
        board,
        person,
        wanted.assignee,
        wanted.body,
        acceptance,
      ))
      use _ <- result.try(
        evidence.check_criteria(
          wanted.body,
          option.flatten(wanted.plan) != None,
        )
        |> shared.refusable,
      )
      action.check_assignee(board, wanted.assignee)
      |> result.replace(#(acceptance, reviewed))
    }
  })
  use outcome <- result.try(
    result_check.create(
      board,
      person,
      task_id,
      wanted.check,
      reviewed,
      fn(store) {
        tasks.create_card(
          store,
          board_id: shared.id(board),
          task_id:,
          title: wanted.title,
          body: wanted.body,
          acceptance:,
          parents: wanted.waits_for,
          assignee: wanted.assignee,
          model: wanted.model,
          chat_model: None,
          priority:,
        )
      },
    ),
  )
  plan_new(board, task_id, wanted.plan, outcome) |> result.replace(outcome)
}

/// A repeat writes the plan only if the first call did not, and only while the
/// card has not started.
fn plan_new(
  board: Board,
  task_id: String,
  plan: Option(Option(task_goals.Goal)),
  outcome: tasks.Outcome,
) -> Result(Nil, Problem) {
  let goals = shared.goals(board.context)
  case plan {
    Some(Some(goal)) -> {
      use now <- result.try(task_goals.plan(goals, task_id) |> shared.refusable)
      use <- bool.guard(outcome == tasks.Repeated && now.goal != None, Ok(Nil))
      case task_goals.set_goal(goals, task_id, Some(goal)) {
        Error(tasks.NotAllowed) if outcome == tasks.Repeated -> Ok(Nil)
        Ok(Nil) -> Ok(Nil)
        Error(tasks.NotAllowed as refusal)
        | Error(tasks.Invalid(..) as refusal)
        | Error(tasks.UnknownTask as refusal)
        | Error(tasks.IdReused as refusal)
        | Error(tasks.Cycle as refusal)
        | Error(tasks.StaleClaim as refusal)
        | Error(tasks.ClaimKeyReused as refusal)
        | Error(tasks.TryAgain as refusal)
        | Error(tasks.Failed(..) as refusal) -> Error(shared.Refused(refusal))
      }
    }
    Some(None) | None -> Ok(Nil)
  }
}
