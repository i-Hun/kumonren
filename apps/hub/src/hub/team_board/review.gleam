//// One step of the existing board pass. A submitted claim, its reviewer
//// opening and its answer are all durable; there is no in-memory queue.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_model
import hub/task_evidence as evidence
import hub/team_board/card_limit
import hub/team_board/due
import hub/team_board/review_delivery as delivery
import hub/team_board/review_notice
import hub/team_board/review_policy as policy
import hub/team_board/review_turn as reviewer
import hub/team_board/review_work as work
import hub/team_board/runs
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/start
import sessions
import task_acceptance
import task_assignments.{type Review}
import task_threads
import tasks

pub fn step(board: Board, task: tasks.Task) -> Result(Nil, Problem) {
  use <- bool.guard(
    task.status != tasks.Ready && task.status != tasks.Review,
    Ok(Nil),
  )
  use review <- result.try(policy.state(board, task))
  use <- bool.guard(review.stopped != None, Ok(Nil))
  use config <- result.try(policy.read(task.body, review))
  use attempts <- result.try(shared.attempts(board, task.task_id))
  use last <- result.try(
    list.last(attempts)
    |> result.replace_error(shared.Refused(tasks.StaleClaim)),
  )
  use <- bool.guard(last.claim_no != task.claim_no, Ok(Nil))
  let stop_review = fn(reason, to_person) {
    use _ <- result.try(stop_turn(board, review))
    task_assignments.stop_review(
      board.context.database,
      shared.id(board),
      task,
      review,
      reason,
      to_person:,
    )
    |> shared.refusable
  }
  let stop = fn(reason) { stop_review(reason, review_notice.unjudged(reason)) }
  use reason <- result.try(policy.limit(board.context, config, review))
  case reason, shared.worker(last) {
    Some(reason), shared.Person(..) | Some(reason), shared.Agent(..) ->
      stop(reason)
    None, shared.Person(..) -> stop("review: missing agent submission")
    None, shared.Agent(person:, origin:) -> {
      case due.permission(board.context, person, shared.id(board)) {
        due.Unknown -> Error(shared.Refused(tasks.TryAgain))
        due.Denied -> stop("review: starter no longer authorized")
        due.Allowed if task.status == tasks.Ready -> {
          use <- bool.lazy_guard(
            last.answer != Some(task_assignments.SentBack),
            fn() {
              case policy.retry_limit(config, attempts) {
                Some(reason) -> stop(reason)
                None -> Ok(Nil)
              }
            },
          )
          use _ <- result.try(stop_turn(board, review))
          case policy.retry_limit(config, attempts) {
            Some(reason) -> stop(reason)
            None -> {
              // A return authorizes another attempt at the confirmed price
              // only. A member can still confirm a new model with Start.
              use <- bool.guard(
                policy.retry_note(board.context, task, last) != None,
                Ok(Nil),
              )
              start.run(board, person, task, task.claim_no)
              |> result.replace(Nil)
            }
          }
        }
        due.Allowed ->
          case last.result {
            None -> stop("review: missing submission")
            Some(text) -> {
              use decision <- result.try(submission(
                board,
                task,
                config,
                review,
                text,
                person,
                origin,
                last.claim_no,
              ))
              case decision {
                reviewer.Pending -> Ok(Nil)
                reviewer.Stop(reason) -> stop("review: " <> reason)
                reviewer.StopAndHold(reason) ->
                  stop_review("review: " <> reason, False)
                reviewer.Approved -> {
                  // A turn could have settled its last charge during this pass.
                  use reason <- result.try(policy.limit(
                    board.context,
                    config,
                    review,
                  ))
                  case reason {
                    Some(reason) -> stop(reason)
                    None -> approved(board, task, text, review)
                  }
                }
                reviewer.Changes(note) -> {
                  use changed <- result.try(
                    tasks.send_back(
                      board.store,
                      shared.id(board),
                      task.task_id,
                      last.claim_no,
                      Some(note),
                    )
                    |> shared.refusable,
                  )
                  use <- bool.guard(changed == tasks.Repeated, Ok(Nil))
                  use now <- result.try(shared.get(board, task.task_id))
                  use <- bool.guard(
                    now.claim_no != last.claim_no || now.status != tasks.Ready,
                    Ok(Nil),
                  )
                  step(board, now)
                }
              }
            }
          }
      }
    }
  }
}

/// Under a limit the agents only advise: a person accepts what they approved.
fn approved(
  board: Board,
  task: tasks.Task,
  text: String,
  review: Review,
) -> Result(Nil, Problem) {
  shared.refusable({
    use board <- card_limit.held(board)
    use person <- result.try(card_limit.needs_person(board, task))
    case person {
      True ->
        task_acceptance.leave_to_person(
          board.context.database,
          shared.id(board),
          task,
        )
      False ->
        task_assignments.accept_review(
          board.store,
          shared.id(board),
          task,
          text,
          review,
        )
        |> result.replace(Nil)
    }
  })
}

fn submission(
  board: Board,
  task: tasks.Task,
  config: policy.Policy,
  review: Review,
  text: String,
  person: String,
  origin: Int,
  claim_no: Int,
) -> Result(reviewer.Decision, Problem) {
  use <- bool.guard(
    !evidence.present(text),
    Ok(reviewer.Stop("missing worker evidence")),
  )
  use <- bool.guard(
    !work.matches(config.work, text),
    Ok(reviewer.Stop("stale or missing change pin")),
  )
  use found <- result.try(runs.turn_with_cycles(
    board,
    person,
    origin,
    task.task_id,
  ))
  case found {
    Some(#(_, sessions.Turn(turn_id: worker, state: sessions.Done(..)), cycles)) -> {
      use <- bool.guard(
        !list.contains(review.turns, worker),
        Ok(reviewer.Stop("missing worker turn")),
      )
      let gates = work.gates(config.work)
      use independent <- result.try(reviewer.independent(
        board,
        worker,
        cycles,
        gates,
      ))
      use <- bool.guard(
        !independent,
        Ok(reviewer.Stop("worker cannot review itself")),
      )
      use found <- result.try(delivery.subject(
        board,
        task,
        config,
        review,
        text,
        worker,
        claim_no,
      ))
      case found {
        Error(delivery.Feedback(missing)) -> Ok(reviewer.Changes(missing))
        Ok(subject) -> {
          use previous, gate <- list.try_fold(gates, reviewer.Approved)
          case previous {
            reviewer.Approved ->
              reviewer.check(
                board,
                task,
                person,
                origin,
                config,
                text,
                subject,
                review,
                gate,
              )
            reviewer.Pending
            | reviewer.Changes(_)
            | reviewer.Stop(_)
            | reviewer.StopAndHold(_) -> Ok(previous)
          }
        }
      }
    }
    None
    | Some(#(_, sessions.Turn(_, sessions.Running), _))
    | Some(#(_, sessions.Turn(_, sessions.Waiting), _))
    | Some(#(_, sessions.Turn(_, sessions.Stopping), _))
    | Some(#(_, sessions.Turn(_, sessions.Stopped), _))
    | Some(#(_, sessions.Turn(_, sessions.Failed(_)), _)) ->
      Ok(reviewer.Stop("missing worker turn"))
  }
}

/// Stop only the opening of the revision the member saw. The periodic pass
/// also does this if the hub dies immediately after recording the answer.
pub fn returned(
  board: Board,
  task: tasks.Task,
  claim_no: Int,
  note: option.Option(String),
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    shared.requires_evidence(board, task)
      && string.trim(option.unwrap(note, "")) == "",
    Error(shared.Refused(tasks.Invalid("note"))),
  )
  use current <- result.try(
    case task.agent_review && task.claim_no == claim_no {
      True -> policy.state(board, task) |> result.map(Some)
      False -> Ok(None)
    },
  )
  use <- bool.guard(
    case current {
      Some(task_assignments.Review(stopped: Some(_), ..)) -> True
      None | Some(task_assignments.Review(stopped: None, ..)) -> False
    },
    Error(shared.Refused(tasks.NotAllowed)),
  )
  use outcome <- result.try(
    tasks.send_back(board.store, shared.id(board), task.task_id, claim_no, note)
    |> shared.refusable,
  )
  case current {
    None -> Ok(outcome)
    Some(review) -> stop_turn(board, review) |> result.replace(outcome)
  }
}

pub fn cancel(board: Board, task: tasks.Task) -> Result(Nil, Problem) {
  use <- bool.guard(!task.agent_review, Ok(Nil))
  use current <- result.try(shared.get(board, task.task_id))
  use review <- result.try(policy.state(board, current))
  stop_turn(board, review)
}

/// A human return or cancellation supersedes a review in flight.
fn stop_turn(board: Board, review: Review) -> Result(Nil, Problem) {
  let openings = option.values([review.verification, review.opening])
  use #(session, turn) <- list.try_each(openings)
  case sessions.read_turn(board.context.database, turn) {
    Error(refusal) ->
      case refusal == sessions.UnknownTurn {
        True -> Ok(Nil)
        False -> Error(shared.Turn(refusal))
      }
    Ok(state) ->
      runs.stop_turn(board.context, session, sessions.Turn(turn, state))
  }
}

/// A hub may have died after claiming the retry but before inbox acceptance.
pub fn resume(
  board: Board,
  task: tasks.Task,
  person: String,
  origin: Int,
) -> Result(Nil, Problem) {
  use <- bool.guard(!task.agent_review || task.claim_no != origin, Ok(Nil))
  // A goal between cycles has a binding but no current turn. Only its
  // goal loop may deliver the next message.
  use bound <- result.try(
    task_threads.current(board.context.database, shared.id(board), task.task_id)
    |> shared.refusable,
  )
  use <- bool.guard(bound != None, Ok(Nil))
  case due.permission(board.context, person, shared.id(board)) {
    due.Unknown -> Error(shared.Refused(tasks.TryAgain))
    due.Denied -> {
      let note = "review: starter no longer authorized"
      block(board, task, note, review_notice.of(note))
    }
    due.Allowed -> {
      use reason <- result.try(running_limit(board, task))
      case reason {
        Some(note) -> block(board, task, note, review_notice.of(note))
        None -> {
          let resumed = start.run(board, person, task, origin - 1)
          case
            resumed == Error(shared.Turn(sessions.ModelUnavailable))
            || resumed == Error(shared.Turn(sessions.ModelNotSelected))
          {
            True ->
              block(
                board,
                task,
                card_model.note(task.model),
                Some(card_model.notice(task.model)),
              )
            False -> result.replace(resumed, Nil)
          }
        }
      }
    }
  }
}

pub fn running_limit(
  board: Board,
  task: tasks.Task,
) -> Result(option.Option(String), Problem) {
  policy.running_limit(board, task)
}

fn block(
  board: Board,
  task: tasks.Task,
  note: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, Problem) {
  tasks.block_noticed(
    board.store,
    shared.id(board),
    task.task_id,
    task.claim_no,
    tasks.NeedsInput,
    note,
    notice,
  )
  |> shared.refusable
  |> result.replace(Nil)
}
