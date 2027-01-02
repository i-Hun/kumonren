//// Moves a running task of the agent to where its turn is. The agent has no
//// way to do it itself. Every step is safe to repeat and to run in several
//// hubs; a periodic actor does it for tasks that nobody looks at.

import audit
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/answer
import hub/answer_note
import hub/card_model
import hub/context.{type Context}
import hub/task_evidence as evidence
import hub/team_board/attempt_end
import hub/team_board/card_limit
import hub/team_board/cycles
import hub/team_board/declared
import hub/team_board/due_cards
import hub/team_board/part_run
import hub/team_board/part_stop
import hub/team_board/personal
import hub/team_board/review
import hub/team_board/review_notice
import hub/team_board/runs
import hub/team_board/shared.{type Board, type Problem, Agent, Person}
import hub/team_board/stuck_cards
import hub/web_providers
import sessions
import task_assignments
import task_goals
import task_threads.{type Run, Run}
import tasks
import wisp

const every_ms = 2000

/// The characters that a result of a task may have.
const result_limit = 100_000

/// Settles the task, if the agent runs it. The task must be one of this board.
/// The answer is the turn that it read for a running task of the agent.
pub fn task(
  context: Context,
  team: String,
  task: tasks.Task,
) -> Option(sessions.Turn) {
  on_board(shared.new(context, team, audit.Engine), task)
}

pub fn on_board(board: Board, task: tasks.Task) -> Option(sessions.Turn) {
  case task.status == tasks.Running && task.assignee == Some(shared.agent) {
    True ->
      case
        running(
          shared.Board(..board, store: board.context.board_store(audit.Engine)),
          task,
        )
      {
        Ok(turn) -> turn
        Error(problem) -> {
          report(task.task_id, Error(problem))
          None
        }
      }
    False -> None
  }
}

fn running(
  board: Board,
  task: tasks.Task,
) -> Result(Option(sessions.Turn), Problem) {
  use attempts <- result.try(shared.attempts(board, task.task_id))
  let latest =
    list.last(attempts)
    |> result.map(fn(attempt) { #(attempt, shared.worker(attempt)) })
  case latest {
    Ok(#(attempt, Agent(person:, origin:))) -> {
      use found <- result.try(runs.turn(board, person, origin, task.task_id))
      case found {
        None if board.owner != None ->
          personal.missing(board, task) |> result.replace(None)
        None ->
          review.resume(board, task, person, origin) |> result.replace(None)
        Some(#(session_id, turn)) -> {
          let run =
            Run(
              shared.id(board),
              task.task_id,
              origin,
              session_id,
              turn.turn_id,
              person,
            )
          let moved = follow(board, task, attempt, run, turn.state)
          report(task.task_id, moved)
          Ok(Some(turn))
        }
      }
    }
    Ok(#(_, Person(..))) | Error(Nil) -> Ok(None)
  }
}

fn follow(
  board: Board,
  task: tasks.Task,
  attempt: task_assignments.Attempted,
  run: Run,
  state: sessions.State,
) -> Result(Nil, Problem) {
  let board_id = shared.id(board)
  let task_id = task.task_id
  let end = fn(change) {
    attempt_end.end_attempt(board, task, attempt, change)
    |> result.replace(Nil)
  }
  // Review limits also end a running attempt: stop its turn, then block.
  let limit = fn(go_on) {
    use reason <- result.try(review.running_limit(board, task))
    case reason {
      None -> go_on()
      Some(note) -> {
        use _ <- result.try(runs.stop_turn(
          board.context,
          run.session_id,
          sessions.Turn(run.turn_id, state),
        ))
        use claim_no <- end
        tasks.block_noticed(
          board.store,
          board_id,
          task_id,
          claim_no,
          tasks.NeedsInput,
          note,
          review_notice.of(note),
        )
      }
    }
  }
  let ran = part_run.of_split(board.context, task_id, run.claim_no, shared.Turn)
  use part <- result.try(ran)
  use <- bool.lazy_guard(board.owner != None && !part, fn() {
    let follow = fn() {
      // Renew the revision that holds the binding; finish keeps the origin.
      let binding = Run(..run, claim_no: attempt.claim_no)
      personal.follow(board, task, binding, state, fn(stored) {
        attempt_end.unless_goal(board, task, attempt, fn() {
          finish(board, task, attempt, run, stored)
        })
      })
    }
    case state {
      sessions.Running | sessions.Waiting | sessions.Stopping -> limit(follow)
      sessions.Done(..) | sessions.Failed(..) | sessions.Stopped -> follow()
    }
  })
  case state {
    sessions.Done(answer:, ..) -> {
      use <- declared.or_block(board, task, attempt, run.turn_id)
      attempt_end.unless_goal(board, task, attempt, fn() {
        finish(board, task, attempt, run, answer)
      })
    }
    sessions.Failed(code:) -> {
      use claim_no <- end
      card_model.block_failed(
        board.store,
        board_id,
        task_id,
        claim_no,
        code,
        attempt.model,
        acted: False,
      )
    }
    sessions.Stopped -> {
      // A goal past its limits was stopped for them: the hub that did it may
      // not have lived to block the card.
      use reason <- result.try(case board.owner {
        None ->
          limit_reached(board, task, run.claim_no)
          |> result.map(
            option.map(_, fn(note) { #(note, review_notice.of(note)) }),
          )
        Some(_) ->
          part_stop.reason(board.context, run.session_id) |> result.map(Some)
      })
      use claim_no <- end
      case reason {
        None -> tasks.release(board.store, board_id:, task_id:, claim_no:)
        Some(#(note, notice)) ->
          tasks.block_noticed(
            board.store,
            board_id,
            task_id,
            claim_no,
            tasks.NeedsInput,
            note,
            notice,
          )
      }
    }
    sessions.Running | sessions.Waiting | sessions.Stopping ->
      limit(fn() { attempt_end.keep_lease(board, task_id, attempt.claim_no) })
  }
}

/// Both a classic turn and a passed goal submit exactly the text the reviewer
/// will see. Check after clipping: evidence outside the stored result is lost.
pub fn finish(
  board: Board,
  task: tasks.Task,
  attempt: task_assignments.Attempted,
  run: Run,
  stored: String,
) -> Result(Nil, Problem) {
  let stored = answer_note.present(stored)
  let required = shared.requires_evidence(board, task)
  let text = case required || board.owner != None {
    True -> answer.personal(stored) |> result.unwrap(stored)
    False -> stored
  }
  let text = clip(text, result_limit)
  let board_id = shared.id(board)
  let task_id = task.task_id
  attempt_end.end_attempt(board, task, attempt, fn(claim_no) {
    use board <- card_limit.held(board)
    use task <- result.try(card_limit.ending(board, task))
    let missing =
      required
      && {
        task.acceptance != task_assignments.needs_review
        || string.contains(text, "\u{0000}")
        || !evidence.present(text)
      }
    case missing {
      True ->
        tasks.block(
          board.store,
          board_id:,
          task_id:,
          claim_no:,
          reason: tasks.NeedsInput,
          note: "Unblock and start again. "
            <> evidence.for_card_for(task.body, task.agent_review),
        )
      False -> {
        let reply = answer.personal(stored) |> result.unwrap(text)
        task_threads.finish(
          board.store,
          run,
          claim_no,
          text,
          clip(reply, result_limit),
        )
      }
    }
  })
  |> result.replace(Nil)
}

/// Why the goal of this attempt may not go on, none for a classic card.
fn limit_reached(
  board: Board,
  task: tasks.Task,
  origin: Int,
) -> Result(Option(String), Problem) {
  use reason <- result.try(review.running_limit(board, task))
  use <- bool.guard(reason != None, Ok(reason))
  let task_id = task.task_id
  let goals = shared.goals(board.context)
  use plan <- result.try(task_goals.plan(goals, task_id) |> shared.refusable)
  case plan.goal {
    None -> Ok(None)
    Some(goal) -> {
      use found <- result.try(
        task_goals.cycles(goals, task_id) |> shared.refusable,
      )
      list.filter(found, fn(cycle) { cycle.key.claim_no == origin })
      |> cycles.limit_reached(board.context, goal, _)
    }
  }
}

/// PostgreSQL counts code points.
pub fn clip(text: String, limit: Int) -> String {
  text
  |> string.to_utf_codepoints
  |> list.take(limit)
  |> string.from_utf_codepoints
}

fn report(task_id: String, outcome: Result(Nil, Problem)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(problem) -> {
      // Somebody else moved the task between the read and the write.
      let moved = [
        shared.Refused(tasks.StaleClaim),
        shared.Refused(tasks.NotAllowed),
      ]
      case list.contains(moved, problem) {
        True -> Nil
        False ->
          wisp.log_warning(
            "task not settled: " <> task_id <> ": " <> string.inspect(problem),
          )
      }
    }
  }
}

pub fn supervised(
  context: Context,
  settle_splits: fn(Context) -> Nil,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, settle_splits, period_ms: every_ms) })
}

pub fn start(
  context: Context,
  settle_splits: fn(Context) -> Nil,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    web_providers.pass(context, "tasks not settled", pass)
    web_providers.pass(context, "splits not settled", settle_splits)
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

fn settle_one(board: Board, task_id: String) -> Nil {
  case shared.get(board, task_id) {
    Ok(found) -> {
      let _turn = on_board(board, found)
      Nil
    }
    Error(problem) -> report(task_id, Error(problem))
  }
}

/// Settles the running tasks of the agent whose turn ended, on all boards.
pub fn pass(context: Context) -> Nil {
  case due_cards.read(context, context.board_store(audit.Engine)) {
    Ok(found) -> {
      use #(board_id, task_id) <- list.each(found)
      on_its_board(context, board_id, settle_one(_, task_id))
    }
    Error(refusal) ->
      wisp.log_warning("tasks not settled: " <> string.inspect(refusal))
  }
  personal.stop_cancelled(context)
  stuck_cards.notify(context)
  case task_assignments.pending_reviews(context.database) {
    Error(refusal) ->
      wisp.log_warning("reviews not settled: " <> string.inspect(refusal))
    Ok(found) -> {
      use #(board_id, task_id) <- list.each(found)
      on_its_board(context, board_id, review_one(_, task_id))
    }
  }
}

fn on_its_board(
  context: Context,
  board_id: String,
  next: fn(Board) -> Nil,
) -> Nil {
  case board_id {
    "team/" <> team -> next(shared.new(context, team, audit.Engine))
    "person/" <> owner -> next(shared.personal(context, owner, audit.Engine))
    _ -> Nil
  }
}

fn review_one(board: Board, task_id: String) -> Nil {
  let outcome = {
    use current <- result.try(shared.get(board, task_id))
    review.step(board, current)
  }
  report(task_id, outcome)
}
