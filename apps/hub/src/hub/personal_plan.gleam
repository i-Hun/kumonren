//// What the agent does with cards that run on their own: a whole project in
//// one call, and the changes of cards that have not started.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_model
import hub/person_calls
import hub/personal_work.{type Call} as work
import hub/task_answer.{type Answer, type Problem, ForAgent, Planned, Refused}
import hub/task_evidence
import hub/team_board/shared
import person_autonomy
import task_assignments
import task_models
import task_personal
import task_plans
import task_priority.{type Priority}
import task_stuck
import tasks

/// Appended to the goal of a project, so that its own run closes it.
const closing =
  "\n\nThis card ends the project. Its parts are the prerequisites: check their results against the goal and report the result of the whole project."

/// One card of a plan. `ref` names it for the cards that wait for it.
pub type Item {
  Item(
    ref: Option(String),
    title: String,
    body: String,
    assignee: Option(String),
    waits_for: List(String),
    model: Option(String),
  )
}

pub type Target {
  Target(
    assignee: Option(String),
    parents: List(String),
    acceptance: task_assignments.Acceptance,
  )
}

/// Never silently drop a field that the model meant.
pub fn item() -> decode.Decoder(Item) {
  let text = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  use title <- decode.field("title", decode.string)
  use body <- decode.optional_field("body", "", decode.string)
  use ref <- text("ref")
  use assignee <- text("assignee")
  use model <- text("model")
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let item = Item(ref:, title:, body:, assignee:, waits_for:, model:)
  let known = ["ref", "title", "body", "assignee", "waits_for", "model"]
  case list.all(dict.keys(fields), list.contains(known, _)) {
    True -> decode.success(item)
    False -> decode.failure(item, "a card of a plan")
  }
}

/// A plan of cards that run on their own, not of the steps of a chat.
pub fn of_cards(items: List(Item)) -> Bool {
  list.any(items, fn(item) { item.assignee != None })
}

pub fn create(
  call: Call,
  id: String,
  title: String,
  body: String,
  target: Target,
  model: Option(String),
  chat_model: Option(String),
  priority: Priority,
) -> Result(tasks.Outcome, Problem) {
  use outcome <- result.try(
    tasks.create_card(
      call.store,
      board_id: call.board,
      task_id: id,
      title:,
      body:,
      acceptance: target.acceptance,
      parents: target.parents,
      assignee: target.assignee,
      model:,
      chat_model:,
      priority:,
    )
    |> task_answer.refusable,
  )
  // Roll back the whole add or plan, but honour a pre-existing receipt.
  use <- bool.guard(
    outcome == tasks.Applied && task_evidence.required(body),
    Error(Refused(tasks.Invalid("agent_review"))),
  )
  Ok(outcome)
}

fn invalid(field: String) -> Result(a, Problem) {
  Error(Refused(tasks.Invalid(field)))
}

fn assignee(
  owner: String,
  wanted: Option(String),
) -> Result(Option(String), Problem) {
  case wanted {
    Some("agent") | Some("draft") -> Ok(wanted)
    Some("me") -> Ok(Some(owner))
    Some(_) | None -> invalid("assignee")
  }
}

/// A card waits only for cards before it, so a plan cannot hold a cycle. A
/// name that is no `ref` of the plan is the id of a card of the board.
fn resolve(
  item: Item,
  refs: Dict(String, String),
  all: List(String),
) -> Result(List(String), Problem) {
  list.try_map(item.waits_for, fn(name) {
    case dict.get(refs, name) {
      Ok(id) -> Ok(id)
      Error(Nil) ->
        case list.contains(all, name) {
          True -> invalid("waits_for")
          False -> Ok(name)
        }
    }
  })
}

fn refs_of(items: List(Item)) -> List(String) {
  list.filter_map(items, fn(item) { option.to_result(item.ref, Nil) })
}

fn check(
  title: String,
  body: String,
  items: List(Item),
) -> Result(Nil, Problem) {
  use <- bool.guard(string.trim(title) == "", invalid("title"))
  use <- bool.guard(string.trim(body) == "", invalid("body"))
  let refs = refs_of(items)
  use <- bool.guard(list.unique(refs) != refs, invalid("ref"))
  list.try_each(items, fn(item) {
    case item.assignee == Some(shared.agent) && string.trim(item.body) == "" {
      True -> invalid("body")
      False -> Ok(Nil)
    }
  })
}

fn digest(
  title: String,
  body: String,
  model: Option(String),
  items: List(Item),
) -> String {
  let card = fn(item: Item) {
    json.preprocessed_array([
      json.nullable(item.ref, json.string),
      json.string(item.title),
      json.string(item.body),
      json.nullable(item.assignee, json.string),
      json.array(item.waits_for, json.string),
      json.nullable(item.model, json.string),
    ])
  }
  let request =
    json.preprocessed_array([
      json.string(title),
      json.string(body),
      json.nullable(model, json.string),
      json.array(items, card),
    ])
  shared.digest([json.to_string(request)])
}

/// The project, its cards and their links are stored together or not at all.
pub fn project(
  call: Call,
  owner: String,
  title: String,
  body: String,
  model: Option(String),
  items: List(Item),
) -> Result(Answer, Problem) {
  use _ <- result.try(check(title, body, items))
  let key = work.derived(call, "plan", [])
  use outcome <- result.try(
    task_models.plan(
      call.tx,
      call.board,
      key,
      digest(title, body, model, items),
    )
    |> task_answer.refusable,
  )
  let numbered =
    list.index_map(items, fn(item, index) {
      #(key <> "-" <> int.to_string(index), item)
    })
  let project = key <> "-project"
  use _ <- result.try(case outcome {
    tasks.Repeated -> Ok(Nil)
    tasks.Applied -> store(call, owner, project, title, body, model, numbered)
  })
  use whole <- result.try(work.get(call, project))
  use parts <- result.try(
    list.try_map(numbered, fn(pair) {
      use task <- result.map(work.get(call, pair.0))
      #({ pair.1 }.ref, task)
    }),
  )
  use plan <- result.map(
    task_plans.membership(call.tx, call.board, project)
    |> task_answer.refusable,
  )
  Planned(whole, parts, option.map(plan, fn(p) { p.held }) == Some(True))
}

fn store(
  call: Call,
  owner: String,
  project: String,
  title: String,
  body: String,
  model: Option(String),
  numbered: List(#(String, Item)),
) -> Result(Nil, Problem) {
  let all = refs_of(list.map(numbered, fn(pair) { pair.1 }))
  use asks <- result.try(
    task_plans.asks(call.tx, call.board) |> task_answer.refusable,
  )
  // One card starts at once; a mistake in a plan of many is expensive.
  let waits = asks && list.length(numbered) > 1
  use decides <- result.try(
    person_calls.lets(
      call.context,
      call.tx,
      owner,
      call.grant.session_id,
      person_autonomy.Plan,
    )
    |> result.replace_error(Refused(tasks.TryAgain)),
  )
  let held = waits && !decides
  use _ <- result.try(
    card_model.validate(call.context, model) |> task_answer.refusable,
  )
  use _ <- result.try(
    list.try_fold(numbered, dict.new(), fn(refs, pair) {
      let #(id, item) = pair
      use assigned <- result.try(assignee(owner, item.assignee))
      use parents <- result.try(resolve(item, refs, all))
      use _ <- result.try(
        card_model.validate(call.context, item.model)
        |> task_answer.refusable,
      )
      // The person accepts the result of the project, not of each part.
      let target = Target(assigned, parents, task_assignments.no_review)
      use _ <- result.try(create(
        call,
        id,
        item.title,
        item.body,
        target,
        option.or(item.model, model),
        Some(call.chat_model),
        task_priority.normal,
      ))
      use _ <- result.try(enroll(call, id, project, held))
      use _ <- result.map(
        task_stuck.noted_idea(call.tx, id, assigned) |> task_answer.refusable,
      )
      case item.ref {
        Some(ref) -> dict.insert(refs, ref, id)
        None -> refs
      }
    }),
  )
  let board = shared.personal(call.context, owner, audit.Engine)
  let target =
    Target(
      Some(shared.agent),
      list.map(numbered, fn(pair) { pair.0 }),
      shared.acceptance(board, Some(shared.agent)),
    )
  use _ <- result.try(create(
    call,
    project,
    title,
    body <> closing,
    target,
    model,
    Some(call.chat_model),
    task_priority.normal,
  ))
  use _ <- result.try(enroll(call, project, project, held))
  case waits && decides {
    True ->
      task_stuck.noted(call.tx, call.board, project, "plan")
      |> task_answer.refusable
    False -> Ok(Nil)
  }
}

fn enroll(
  call: Call,
  task: String,
  project: String,
  held: Bool,
) -> Result(Nil, Problem) {
  use _ <- result.try(
    task_personal.origin(
      call.tx,
      call.board,
      task,
      call.grant.session_id,
      call.grant.turn_id,
    )
    |> task_answer.refusable,
  )
  task_plans.join(call.tx, task, project, held) |> task_answer.refusable
}

/// A plan of the steps of a chat. The receipt commits with the ordered set. The digest covers the entire
/// request, including its length, so a shorter or longer retry cannot succeed.
pub fn steps(
  call: Call,
  model: Option(String),
  items: List(Item),
) -> Result(Answer, Problem) {
  use <- bool.guard(
    items == []
      || list.length(items) > 50
      || list.any(items, fn(card) {
      card.ref != None || card.waits_for != [] || card.model != None
    }),
    Error(Refused(tasks.Invalid("cards"))),
  )
  let canonical =
    json.preprocessed_array([
      json.nullable(model, json.string),
      json.array(items, fn(card) {
        json.array([card.title, card.body], json.string)
      }),
    ])
    |> json.to_string
  let key = work.derived(call, "plan", [])
  use outcome <- result.try(
    task_models.plan(call.tx, call.board, key, shared.digest([canonical]))
    |> task_answer.refusable,
  )
  use _ <- result.try(case outcome {
    tasks.Repeated -> Ok(Nil)
    tasks.Applied ->
      card_model.validate(call.context, model) |> task_answer.refusable
  })
  let indexed = list.index_map(items, fn(card, index) { #(card, index) })
  use found <- result.map(
    list.try_map(indexed, fn(pair) {
      let id = key <> "-" <> int.to_string(pair.1)
      use _ <- result.try(case outcome {
        tasks.Applied ->
          create(
            call,
            id,
            { pair.0 }.title,
            { pair.0 }.body,
            Target(None, [], task_assignments.no_review),
            model,
            Some(call.chat_model),
            task_priority.normal,
          )
        tasks.Repeated -> Ok(tasks.Repeated)
      })
      work.get(call, id)
    }),
  )
  ForAgent(found, card_model.names(call.context))
}
