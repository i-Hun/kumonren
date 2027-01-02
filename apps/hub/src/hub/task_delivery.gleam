//// One lock order: session, then card. The card serializes start with posts;
//// the session serializes posts with completion and the engine's journal.

import gleam/bool
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set
import hub/context.{type Context}
import hub/team_board/shared
import identity
import people
import pog
import session_task
import sessions
import storage
import task_comments
import task_goals
import task_personal
import task_threads.{type Run, Run}
import tasks

pub fn failed(failure: storage.Failure) -> tasks.Refusal {
  case failure {
    storage.Unavailable -> tasks.TryAgain
    storage.Constraint(name) -> tasks.Failed("constraint " <> name)
    storage.Defect(detail) -> tasks.Failed(detail)
  }
}

/// Called in the opening transaction. A cycle that accidentally steered a
/// private follow-up is not itself a turn. Never bind to that follow-up.
pub fn opening(
  tx: pog.Connection,
  board: String,
  key: task_goals.Key,
  starter: String,
  session: String,
  sequence: Int,
) -> Result(Nil, sessions.Refusal) {
  let first = key.cycle_no == 1
  let personal = board == "person/" <> starter
  // A personal card starts a conversation of its own.
  use <- bool.guard(
    personal && first && sequence != 1,
    Error(sessions.TurnStopped),
  )
  use <- bool.guard(first && sequence != 1, Ok(Nil))
  let outcome = {
    use target <- result.try(
      session_task.opening(tx, session, sequence) |> result.map_error(failed),
    )
    case target {
      None if personal && first -> Error(tasks.StaleClaim)
      None -> Ok(Nil)
      Some(turn) -> {
        let run = Run(board, key.task_id, key.claim_no, session, turn, starter)
        case first {
          True if personal -> {
            use bound <- result.try(task_threads.bind(tx, run))
            use <- bool.guard(!bound, Error(tasks.StaleClaim))
            use _ <- result.try(task_personal.opened(
              tx,
              run,
              shared.lease_seconds,
            ))
            deliver(tx, run)
          }
          True -> begin(tx, run)
          False -> {
            use latest <- result.try(task_goals.latest_in(
              task_goals.postgres(tx),
              session,
            ))
            use <- bool.guard(latest != Some(#(key, Some(sequence))), Ok(Nil))
            cycle(tx, run, None)
          }
        }
      }
    }
  }
  in_opening(outcome)
}

/// The engine may reclaim a cycle between acceptance and the sender's
/// cancellation check. Only its live binding on that exact opening counts.
pub fn continued(
  db: pog.Connection,
  board: String,
  key: task_goals.Key,
  session: String,
  starter: String,
  sequence: Int,
) -> Result(Bool, tasks.Refusal) {
  use current <- result.try(task_threads.current(db, board, key.task_id))
  case current {
    Some(run) if run.session_id == session && run.starter == starter -> {
      use target <- result.map(
        session_task.opening(db, session, sequence) |> result.map_error(failed),
      )
      target == Some(run.turn_id)
    }
    Some(_) | None -> Ok(False)
  }
}

/// A resend may lose to another sender. Record the winning sequence in
/// the same transaction as the opening, before considering its binding.
pub fn sent(
  tx: pog.Connection,
  board: String,
  key: task_goals.Key,
  starter: String,
  session: String,
  sequence: Int,
  replaces: option.Option(Int),
) -> Result(Nil, sessions.Refusal) {
  use _ <- result.try(
    in_opening(task_goals.sent(
      task_goals.postgres(tx),
      key,
      sequence,
      replaces:,
    )),
  )
  opening(tx, board, key, starter, session, sequence)
}

fn in_opening(
  outcome: Result(Nil, tasks.Refusal),
) -> Result(Nil, sessions.Refusal) {
  case outcome {
    Ok(Nil) -> Ok(Nil)
    Error(tasks.Failed(detail)) -> Error(sessions.StoreDefect(detail))
    Error(tasks.TryAgain) -> Error(sessions.TryAgain)
    Error(tasks.Invalid(_))
    | Error(tasks.IdReused)
    | Error(tasks.Cycle)
    | Error(tasks.NotAllowed)
    | Error(tasks.StaleClaim)
    | Error(tasks.UnknownTask)
    | Error(tasks.ClaimKeyReused) ->
      Error(sessions.StoreDefect("refused task binding"))
  }
}

/// A cycle that was queued behind a private turn (or rerouted on failure)
/// only acquires its own turn later. Prove the exact automated opening before
/// offering task tools or steering. Never match on the text of the message.
pub fn resume_cycle(
  db: pog.Connection,
  board: String,
  key: task_goals.Key,
  starter: String,
  session: String,
  turn: String,
  claim_number: Int,
  sent: Int,
) -> Result(Bool, shared.Problem) {
  use tx <- storage.transaction(db, fn(error) { shared.Refused(failed(error)) })
  let lock = fn() {
    sessions.lock_claim(tx, session, turn, claim_number)
    |> result.map_error(shared.Turn)
  }
  use _ <- result.try(lock())
  use target <- result.try(
    session_task.opening(tx, session, sent)
    |> result.map_error(fn(error) { shared.Refused(failed(error)) }),
  )
  use <- bool.guard(target != Some(turn), Ok(False))
  use latest <- result.try(
    task_goals.latest_in(task_goals.postgres(tx), session) |> shared.refusable,
  )
  use <- bool.guard(latest != Some(#(key, Some(sent))), Ok(False))
  let origin = Run(board, key.task_id, key.claim_no, session, turn, starter)
  use _ <- result.try(
    cycle(tx, origin, Some(shared.lease_seconds)) |> shared.refusable,
  )
  // Waiting for the card may have outlasted the engine lease. Roll back
  // the entire transfer and delivery if the engine no longer holds the turn.
  lock() |> result.replace(True)
}

fn cycle(
  tx: pog.Connection,
  origin: Run,
  recover: option.Option(Int),
) -> Result(Nil, tasks.Refusal) {
  use moved <- result.try(task_threads.cycle(tx, origin, recover))
  case moved {
    Some(run) -> deliver(tx, run)
    None -> Ok(Nil)
  }
}

/// Personal work already holds the live session and the matching card claim
/// in this transaction. The tool cannot choose another delivery address.
pub fn personal(
  tx: pog.Connection,
  grant: identity.Grant,
  board: String,
  task: tasks.Task,
) -> Result(Nil, tasks.Refusal) {
  use owner <- result.try(case board {
    "person/" <> person -> Ok(person)
    _ -> Error(tasks.NotAllowed)
  })
  begin(
    tx,
    Run(
      board,
      task.task_id,
      task.claim_no,
      grant.session_id,
      grant.turn_id,
      owner,
    ),
  )
}

fn begin(tx: pog.Connection, run: Run) -> Result(Nil, tasks.Refusal) {
  use bound <- result.try(task_threads.bind(tx, run))
  case bound {
    True -> deliver(tx, run)
    False -> Ok(Nil)
  }
}

fn display_name(
  tx: pog.Connection,
  author: String,
) -> Result(String, tasks.Refusal) {
  use <- bool.guard(author == people.local_user.id, Ok(people.local_user.name))
  case people.find_person(people.postgres(tx), author) {
    Ok(person) -> Ok(person.name)
    Error(people.TryAgain(_)) -> Error(tasks.TryAgain)
    Error(people.Failed(detail)) -> Error(tasks.Failed(detail))
    Error(people.NotSignedIn)
    | Error(people.AttemptRefused)
    | Error(people.ProviderRefused(_))
    | Error(people.PersonDisabled)
    | Error(people.AwaitingApproval)
    | Error(people.UnknownPerson)
    | Error(people.LocalUser) -> Error(tasks.Failed("unknown comment author"))
  }
}

/// Deliver under both locks, after binding a new turn to its card.
pub fn deliver(tx: pog.Connection, run: Run) -> Result(Nil, tasks.Refusal) {
  use comment <- task_threads.deliver(tx, run)
  use name <- result.try(display_name(tx, comment.author))
  let input =
    json.object([
      #("type", json.string("task_comment")),
      #("task", json.string(run.task)),
      #("id", json.string(comment.id)),
      #("version", json.int(comment.version)),
      #("author", json.string(comment.author)),
      #("name", json.string(name)),
      #("text", json.string(comment.text)),
    ])
    |> json.to_string
  session_task.attach(tx, run.session_id, run.turn_id, input)
  |> result.map_error(failed)
}

/// A binding can change between discovering the session and taking both
/// locks. Roll back just that race and acquire them for the new session.
type Rollback {
  ChangedSession
  Refused(tasks.Refusal)
}

pub fn change(
  context: Context,
  board: String,
  task: String,
  actor: String,
  key: String,
  action: String,
  id: String,
  text: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  let apply = fn() {
    use tx <- storage.transaction(context.database, fn(error) {
      Refused(failed(error))
    })
    use before <- result.try(
      task_threads.current(tx, board, task) |> result.map_error(Refused),
    )
    use _ <- result.try(case before {
      None -> Ok(Nil)
      Some(run) ->
        session_task.lock(tx, run.session_id)
        |> result.map_error(fn(error) { Refused(failed(error)) })
    })
    use outcome <- result.try(
      task_comments.change(tx, board, task, actor, key, action, id, text)
      |> result.map_error(Refused),
    )
    use <- bool.guard(outcome == tasks.Repeated, Ok(outcome))
    use now <- result.try(
      task_threads.current(tx, board, task) |> result.map_error(Refused),
    )
    case now {
      None -> Ok(outcome)
      Some(run) -> {
        use <- bool.guard(
          option.map(before, fn(old) { old.session_id }) != Some(run.session_id),
          Error(ChangedSession),
        )
        update(tx, run, action, id)
        |> result.map_error(Refused)
        |> result.replace(outcome)
      }
    }
  }
  let result = case apply() {
    Error(ChangedSession) -> apply()
    Ok(outcome) -> Ok(outcome)
    Error(Refused(_) as reason) -> Error(reason)
  }
  case result {
    Ok(outcome) -> Ok(outcome)
    Error(Refused(reason)) -> Error(reason)
    Error(ChangedSession) -> Error(tasks.TryAgain)
  }
}

fn update(
  tx: pog.Connection,
  run: Run,
  action: String,
  id: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- result.try(case action {
    "edit" | "delete" -> {
      use old <- result.try(task_threads.previous(tx, run, id))
      case old {
        Some(sequence) ->
          session_task.withdraw(tx, run.session_id, sequence)
          |> result.map_error(failed)
        None -> Ok(Nil)
      }
    }
    _ -> Ok(Nil)
  })
  case action {
    "delete" -> Ok(Nil)
    _ -> deliver(tx, run)
  }
}

pub fn read(
  db: pog.Connection,
  task: String,
) -> Result(List(#(String, Int)), tasks.Refusal) {
  use receipts <- result.try(task_threads.receipts(db, task))
  use <- bool.guard(receipts == [], Ok([]))
  use taken <- result.map(
    session_task.consumed(db, list.map(receipts, fn(row) { row.0 }))
    |> result.map_error(failed),
  )
  let consumed = set.from_list(taken)
  list.filter_map(receipts, fn(row) {
    case set.contains(consumed, row.0) {
      True -> Ok(row.1)
      False -> Error(Nil)
    }
  })
}
