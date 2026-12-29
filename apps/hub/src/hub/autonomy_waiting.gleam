//// The offer to hand the cards that wait already to the agent: how
//// many there are under the settings of now, and one operation that hands them
//// over. Only the person in their own browser asks.

import api_keys
import autonomy_store
import gleam/bool
import gleam/dict.{type Dict}
import gleam/http.{type Method, Get, Post}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import hub/autonomy_api
import hub/context.{type Context}
import hub/conversation_rule
import hub/key_session
import hub/reply
import hub/task_answer
import hub/task_delivery
import hub/team_board/stuck_state
import people.{type Person}
import person_autonomy.{type Aspect}
import pog
import questions
import storage
import task_plans
import task_stuck
import tasks
import turn_sessions
import wisp.{type Request, type Response}

type Waiting {
  Waiting(cards: List(task_stuck.Offer), plans: List(task_plans.Held))
}

type Check {
  Snapshot
  Handover
}

/// The operations on the settings of autonomy, and these two beside them.
pub fn and_settings() -> List(#(Method, List(String), autonomy_api.Operation)) {
  let path = ["autonomy", "waiting"]
  list.append(autonomy_api.operations(), [
    #(Get, path, autonomy_api.in_browser(read)),
    #(Post, path, autonomy_api.in_browser(hand_over)),
  ])
}

fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  found(context, person.id)
  |> result.map(fn(waiting) {
    let cards =
      list.fold(waiting.cards, set.new(), fn(cards, offer) {
        set.insert(cards, offer.card.task)
      })
    // A draft can also be in a held plan; each card is counted once.
    list.fold(waiting.plans, cards, fn(cards, plan) {
      list.fold(plan.cards, cards, set.insert)
    })
    |> set.size
  })
  |> answered
}

fn hand_over(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  hand(context, person.id) |> answered
}

fn answered(counted: Result(Int, tasks.Refusal)) -> Response {
  case counted {
    Ok(count) -> reply.ok([#("cards", json.int(count))], 200)
    Error(refusal) -> task_answer.refused(refusal)
  }
}

fn found(context: Context, person: String) -> Result(Waiting, tasks.Refusal) {
  use waiting <- result.try(
    storage.snapshot(context.database, fn(db) {
      waiting_on(
        db,
        "person/" <> person,
        person,
        autonomy_api.level(context),
        Snapshot,
      )
    })
    |> result.map_error(tasks.failure),
  )
  waiting
}

fn waiting_on(
  db: pog.Connection,
  board: String,
  person: String,
  level: person_autonomy.Level,
  check: Check,
) -> Result(Waiting, tasks.Refusal) {
  use cards <- result.try(task_stuck.waiting_cards(db, board))
  use plans <- result.try(task_plans.held(db, board))
  let projects_in = fn() {
    task_stuck.origins(db, board, list.map(plans, fn(plan) { plan.project }))
  }
  use projects <- result.try(projects_in())
  let sessions = origins(cards, projects)
  use <- bool.guard(sessions == [], Ok(Waiting([], [])))
  use #(sessions, projects, locked) <- result.try(case check {
    Snapshot -> Ok(#(sessions, projects, None))
    Handover -> {
      use locked <- result.try(lock_policy(db, board, person, sessions))
      // Erasure may have changed a project's origin while we waited. Card
      // notices already check the offered origin alongside the current claim.
      use projects <- result.map(projects_in())
      #(origins(cards, projects), projects, Some(locked))
    }
  })
  use paid <- result.try(
    api_keys.paid_sessions(db, sessions)
    |> result.map_error(fn(trouble) {
      key_session.log(trouble)
      tasks.TryAgain
    }),
  )
  let unpaid =
    list.filter(sessions, fn(session) { !set.contains(paid, session) })
  use chains <- result.try(
    conversation_rule.chains(db, board, unpaid)
    |> result.replace_error(tasks.TryAgain),
  )
  let held = fn(session) {
    case locked {
      None -> True
      Some(sessions) -> set.contains(sessions, session)
    }
  }
  // A chain discovered after waiting may include a conversation not locked
  // by this operation. Leave its cards for the next hand-over.
  let chains = case locked {
    None -> chains
    Some(_) -> dict.filter(chains, fn(_, chain) { list.all(chain, held) })
  }
  use modes <- result.try(
    conversation_rule.holding_of(db, chains)
    |> result.replace_error(tasks.TryAgain),
  )
  use settings <- result.try(
    autonomy_store.settings(db, person:) |> result.replace_error(tasks.TryAgain),
  )
  let normal = person_autonomy.resolve(level, settings, None)
  let resolved =
    dict.map_values(modes, fn(_, mode) {
      person_autonomy.resolve(level, settings, Some(mode.mode))
    })
  let lets = fn(origin, aspect) {
    case set.contains(paid, origin) {
      True ->
        held(origin)
        && person_autonomy.mode_value(person_autonomy.Limited, aspect)
        == person_autonomy.AgentDecides
      False ->
        dict.has_key(chains, origin)
        && person_autonomy.value(
          dict.get(resolved, origin) |> result.unwrap(normal),
          aspect,
        )
        == person_autonomy.AgentDecides
    }
  }
  let plans =
    list.filter(plans, fn(plan) {
      case dict.get(projects, plan.project) {
        Ok(origin) -> lets(origin, plan_aspect(plan))
        Error(Nil) -> False
      }
    })
  let cards =
    list.filter(cards, fn(card) { lets(card.origin, aspect(card.wait)) })
  use offers <- result.map(offers_of(db, board, cards))
  Waiting(offers, plans)
}

fn origins(
  cards: List(task_stuck.WaitingCard),
  projects: Dict(String, String),
) -> List(String) {
  list.unique(list.append(
    dict.values(projects),
    list.map(cards, fn(card) { card.origin }),
  ))
}

fn lock_policy(
  tx: pog.Connection,
  board: String,
  person: String,
  sessions: List(String),
) -> Result(Set(String), tasks.Refusal) {
  use links <- result.try(task_stuck.origin_links(tx, board, sessions))
  let sources = list.unique(list.append(sessions, dict.values(links)))
  // Like turn work, lock the sessions in id order before the person's policy
  // and the board. The policy row also fences writers of conversation modes.
  use locked <- result.try(
    turn_sessions.lock_conversations(tx, sources)
    |> result.map_error(tasks.failure),
  )
  use Nil <- result.map(
    autonomy_store.lock(tx, person:) |> result.map_error(tasks.failure),
  )
  set.from_list(locked)
}

fn plan_aspect(plan: task_plans.Held) -> Aspect {
  // Without the project among them, the cards were added to a running plan.
  case list.contains(plan.cards, plan.project) {
    True -> person_autonomy.Plan
    False -> person_autonomy.Grow
  }
}

fn aspect(wait: task_stuck.Wait) -> Aspect {
  case wait {
    task_stuck.Idea -> person_autonomy.Idea
    task_stuck.Blocked(_) -> person_autonomy.Stuck
    task_stuck.Question(_) -> person_autonomy.Ask
    task_stuck.Review -> person_autonomy.Review
  }
}

fn offers_of(
  db: pog.Connection,
  board: String,
  cards: List(task_stuck.WaitingCard),
) -> Result(List(task_stuck.Offer), tasks.Refusal) {
  let turns =
    list.filter_map(cards, fn(card) {
      case card.wait {
        task_stuck.Question(turn) -> Ok(turn)
        task_stuck.Idea | task_stuck.Blocked(_) | task_stuck.Review ->
          Error(Nil)
      }
    })
  use open <- result.try(case turns {
    [] -> Ok(dict.new())
    _ -> questions.open_of(db, turns) |> result.map_error(task_delivery.failed)
  })
  let active =
    list.filter_map(cards, fn(card) {
      case card.wait {
        task_stuck.Question(turn) -> {
          use question <- result.map(dict.get(open, turn))
          #(card, question.id, question.text)
        }
        task_stuck.Blocked(note) -> Ok(#(card, "", note))
        task_stuck.Idea | task_stuck.Review -> Ok(#(card, "", ""))
      }
    })
  use details <- result.map(task_stuck.waiting_details(
    db,
    board,
    list.map(active, fn(entry) { #(entry.0.task, entry.1) }),
  ))
  list.filter_map(active, fn(entry) {
    let #(card, _, reason) = entry
    use detail <- result.try(dict.get(details, card.task))
    let repeats =
      detail.digests != []
      && list.contains(
        detail.digests,
        stuck_state.digest(
          aspect(card.wait),
          reason,
          detail.last_result,
          detail.said,
        ),
      )
    case repeats {
      True -> Error(Nil)
      False -> Ok(task_stuck.Offer(card, detail.comment_id))
    }
  })
}

fn hand(context: Context, person: String) -> Result(Int, tasks.Refusal) {
  let board = "person/" <> person
  use tx <- storage.transaction(context.database, tasks.failure)
  use waiting <- result.try(waiting_on(
    tx,
    board,
    person,
    autonomy_api.level(context),
    Handover,
  ))
  use planned <- result.try(
    task_plans.start_offered(tx, board, waiting.plans, fn(tx, plan) {
      let aspect = plan_aspect(plan)
      let noted = case aspect == person_autonomy.Plan {
        True -> [plan.project]
        False -> plan.cards
      }
      list.try_each(noted, fn(task) {
        task_stuck.noted(tx, board, task, person_autonomy.aspect_id(aspect))
      })
    }),
  )
  use cards <- result.map(task_stuck.queue_offers(tx, board, waiting.cards))
  list.fold(planned, set.from_list(cards), set.insert) |> set.size
}
