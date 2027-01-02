//// What the agent of the creating conversation decides about a stuck card for
//// its person. Each decision is in the history of the card.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_model
import hub/person_calls
import hub/personal_work.{type Call} as work
import hub/task_answer.{type Problem, AskThePerson, Refused, Turn}
import hub/task_evidence
import hub/team_board/shared
import hub/team_board/stuck_state.{type Stuck}
import person_autonomy.{type Aspect}
import questions
import session_activity
import sessions
import task_comments
import task_goals
import task_models
import task_stuck
import task_threads
import tasks

const answer_mark = "[Decided by the person's agent, not typed by the person] "

fn require(allowed: Bool) -> Result(Nil, Problem) {
  use <- bool.guard(!allowed, Error(AskThePerson))
  Ok(Nil)
}

fn unread(found: Result(a, b)) -> Result(a, Problem) {
  result.map_error(found, fn(failure) {
    Refused(tasks.Failed(string.inspect(failure)))
  })
}

/// Whether no person takes part in this turn. A card notice that joins the
/// turn of a person takes none of their rights.
fn automated(call: Call) -> Result(Bool, Problem) {
  session_activity.person_present(call.tx, call.grant.turn_id)
  |> result.map(bool.negate)
  |> unread
}

/// The autonomy of the person in this conversation has to say so.
fn need(call: Call, owner: String, aspect: Aspect) -> Result(Nil, Problem) {
  use lets <- result.try(
    person_calls.lets(
      call.context,
      call.tx,
      owner,
      call.grant.session_id,
      aspect,
    )
    |> unread,
  )
  require(lets)
}

/// A turn without the person names a model only if they let it.
pub fn names_model(
  call: Call,
  owner: String,
  names: Bool,
) -> Result(Nil, Problem) {
  use <- bool.guard(!names, Ok(Nil))
  use automated <- result.try(automated(call))
  use <- bool.guard(!automated, Ok(Nil))
  need(call, owner, person_autonomy.Model)
}

/// Cancels an assigned card with `cancel`. A turn without the person
/// needs `drop` and a card of its own conversation.
pub fn dropping(
  call: Call,
  owner: String,
  task: String,
  cancel: fn() -> Result(a, Problem),
) -> Result(a, Problem) {
  use automated <- result.try(automated(call))
  use <- bool.lazy_guard(!automated, cancel)
  use _ <- result.try(own(call, task))
  use _ <- result.try(need(call, owner, person_autonomy.Drop))
  use cancelled <- result.try(cancel())
  use _ <- result.map(record(call, task, "drop"))
  cancelled
}

/// The card has to report to this conversation.
fn own(call: Call, task: String) -> Result(Nil, Problem) {
  use origin <- result.try(
    task_stuck.origin_of(call.tx, call.board, task) |> task_answer.refusable,
  )
  use <- bool.guard(
    origin != Some(call.grant.session_id),
    Error(Refused(tasks.NotAllowed)),
  )
  Ok(Nil)
}

fn key(call: Call, task: String) -> String {
  work.derived(call, "decide", [task])
}

/// Whether this very call has decided already.
pub fn repeated(call: Call, task: String) -> Result(Bool, Problem) {
  use tried <- result.map(
    task_stuck.tried(call.tx, task) |> task_answer.refusable,
  )
  let key = key(call, task)
  list.any(tried, fn(one) { one.request_key == key })
}

pub fn record(call: Call, task: String, code: String) -> Result(Nil, Problem) {
  task_stuck.decided(call.tx, call.board, task, code, key(call, task))
  |> task_answer.refusable
}

/// The card, what it is stuck on, and the right of this turn to decide it.
pub fn gate(
  call: Call,
  owner: String,
  id: String,
  aspect: Aspect,
) -> Result(#(tasks.Task, Stuck), Problem) {
  gate_with(call, owner, id, aspect, fn(_) { Error(AskThePerson) })
}

/// Only accepting a result can use a person's express request instead of an
/// agent's standing permission. Neither grants a decision kept by the person.
pub fn accepting(
  call: Call,
  owner: String,
  id: String,
  consent: fn(Int) -> Result(Nil, Problem),
) -> Result(#(tasks.Task, Stuck), Problem) {
  use #(task, review) <- result.try(gate_with(
    call,
    owner,
    id,
    person_autonomy.Review,
    consent,
  ))
  use _ <- result.map(require(!review.kept_by_person))
  #(task, review)
}

fn gate_with(
  call: Call,
  owner: String,
  id: String,
  aspect: Aspect,
  consent: fn(Int) -> Result(Nil, Problem),
) -> Result(#(tasks.Task, Stuck), Problem) {
  use task <- result.try(work.get(call, id))
  use _ <- result.try(own(call, id))
  use found <- result.try(
    stuck_state.of(call.tx, call.board, task) |> task_answer.refusable,
  )
  use stuck <- result.try(case found {
    Some(stuck) if stuck.aspect == aspect -> Ok(stuck)
    Some(_) | None -> Error(Refused(tasks.NotAllowed))
  })
  let permission = need(call, owner, aspect)
  use <- bool.lazy_guard(permission == Error(AskThePerson), fn() {
    use <- bool.guard(stuck.kept_by_person, Error(AskThePerson))
    consent(stuck.claim_no) |> result.replace(#(task, stuck))
  })
  use _ <- result.try(permission)
  use automated <- result.try(automated(call))
  use <- bool.guard(!automated, Ok(#(task, stuck)))
  // A card that got stuck again in the same way was not handed over.
  use handed <- result.try(
    task_stuck.handed(
      call.tx,
      id,
      stuck.claim_no,
      stuck.comment_id,
      stuck.digest,
    )
    |> task_answer.refusable,
  )
  use _ <- result.map(require(handed.this_one && !stuck.kept_by_person))
  #(task, stuck)
}

fn blocked(
  call: Call,
  owner: String,
  id: String,
) -> Result(tasks.Task, Problem) {
  use _ <- result.try(work.lock_progress(call, id))
  gate(call, owner, id, person_autonomy.Stuck)
  |> result.map(fn(found) { found.0 })
}

/// A new attempt must not renew a limit that only the person sets.
pub fn bounded(call: Call, task: tasks.Task) -> Result(Nil, Problem) {
  use <- bool.guard(task.agent_review, Error(AskThePerson))
  use plan <- result.try(
    task_goals.plan(task_goals.postgres(call.tx), task.task_id)
    |> task_answer.refusable,
  )
  case plan.goal {
    None -> Ok(Nil)
    Some(goal) -> require(goal.budget_micro == None)
  }
}

fn unblock(call: Call, task: tasks.Task) -> Result(Nil, Problem) {
  use _ <- result.try(bounded(call, task))
  tasks.unblock(call.store, call.board, task.task_id, task.claim_no)
  |> task_answer.refusable
  |> result.replace(Nil)
}

pub fn restart(call: Call, owner: String, id: String) -> Result(Nil, Problem) {
  use task <- result.try(blocked(call, owner, id))
  use _ <- result.try(unblock(call, task))
  record(call, id, "restart")
}

pub fn choose_model(
  call: Call,
  owner: String,
  id: String,
  wanted: Option(Option(String)),
  revision: Option(Int),
) -> Result(Nil, Problem) {
  // Only an explicit null clears a choice.
  use model <- result.try(option.to_result(
    wanted,
    Refused(tasks.Invalid("model")),
  ))
  use task <- result.try(blocked(call, owner, id))
  use _ <- result.try(need(call, owner, person_autonomy.Model))
  use _ <- result.try(
    card_model.validate(call.context, model) |> task_answer.refusable,
  )
  use _ <- result.try(unblock(call, task))
  use _ <- result.try(
    task_models.choose(
      call.tx,
      call.board,
      id,
      option.unwrap(revision, task.claim_no),
      model,
      work.derived(call, "model", []),
    )
    |> task_answer.refusable,
  )
  record(call, id, "model")
}

/// The blocked card waits for these cards and starts again after them.
pub fn split(
  call: Call,
  owner: String,
  id: String,
  parts: List(String),
) -> Result(Nil, Problem) {
  use <- bool.guard(parts == [], Error(Refused(tasks.Invalid("waits_for"))))
  use task <- result.try(blocked(call, owner, id))
  use _ <- result.try(unblock(call, task))
  use _ <- result.try(
    list.try_each(parts, fn(part) {
      tasks.link(call.store, call.board, part, id) |> task_answer.refusable
    }),
  )
  record(call, id, "split")
}

pub fn correct(
  call: Call,
  owner: String,
  id: String,
  title: String,
  body: String,
) -> Result(Nil, Problem) {
  use <- bool.guard(
    string.trim(body) == "",
    Error(Refused(tasks.Invalid("body"))),
  )
  use _ <- result.try(blocked(call, owner, id))
  use _ <- result.try(
    task_comments.correct(
      call.tx,
      call.board,
      id,
      owner,
      work.derived(call, "edit", [id]),
      title,
      body,
      fn(_, _, _, _) {
        case task_evidence.required(body) {
          True -> Error(tasks.Invalid("evidence_review"))
          False -> Ok(Nil)
        }
      },
    )
    |> task_answer.refusable,
  )
  record(call, id, "correct")
}

/// No card lock first: the turn of the card takes its session, then the card.
pub fn answer(
  call: Call,
  owner: String,
  id: String,
  text: String,
) -> Result(Nil, Problem) {
  use <- bool.guard(
    string.trim(text) == "",
    Error(Refused(tasks.Invalid("body"))),
  )
  use #(_, stuck) <- result.try(gate(call, owner, id, person_autonomy.Ask))
  use current <- result.try(
    task_threads.current(call.tx, call.board, id) |> task_answer.refusable,
  )
  use comment <- result.try(
    list.find(stuck.comments, fn(comment) { comment.id == stuck.comment_id })
    |> result.replace_error(Refused(tasks.NotAllowed)),
  )
  use #(run, question) <- result.try(case current, comment.question_id {
    Some(run), Some(question) -> Ok(#(run, question))
    _, _ -> Error(Refused(tasks.NotAllowed))
  })
  use _ <- result.try(
    sessions.wake_turn(call.tx, run.session_id, run.turn_id)
    |> result.map_error(Turn),
  )
  use _ <- result.try(
    case
      questions.answer(
        call.tx,
        id: question,
        turn_id: run.turn_id,
        person: owner,
        text: answer_mark <> text,
      )
    {
      Ok(questions.Stored) -> Ok(Nil)
      Ok(questions.Repeated) | Error(_) -> Error(Refused(tasks.NotAllowed))
    },
  )
  use _ <- result.try(
    task_comments.post(
      call.tx,
      call.board,
      id,
      run.claim_no,
      run.turn_id,
      "decided-" <> shared.digest([id, question]),
      "agent",
      "agent",
      "Answered the question for the person: " <> text,
      None,
    )
    |> task_answer.refusable,
  )
  record(call, id, "answer")
}
