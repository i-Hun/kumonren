//// What one attempt of a goal is, whether its limits are reached, the verdict
//// on the result of a cycle and the message that the verdict asks for.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp
import hub/team_board/cycles
import hub/team_board/judge
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_goals.{type Cycle, type Goal, type Judged}
import tasks

pub type Run {
  Run(
    board: Board,
    task: tasks.Task,
    goal: Goal,
    attempt: task_assignments.Attempted,
    person: String,
    origin: Int,
    name: String,
    session_id: String,
    /// Of this attempt, oldest first.
    cycles: List(Cycle),
  )
}

pub fn spent_or_late(run: Run) -> Result(Option(String), Problem) {
  let late = case run.goal.deadline {
    Some(deadline) -> now() >= deadline
    None -> False
  }
  use <- bool.guard(late, Ok(Some("goal: the deadline has passed")))
  case run.goal.budget_micro {
    None -> Ok(None)
    Some(budget) -> {
      use spent <- result.map(
        list.try_fold(run.cycles, 0, fn(sum, cycle) {
          cycles.cost(run.board.context, cycle) |> result.map(int.add(sum, _))
        }),
      )
      case spent >= budget {
        True -> Some("goal: the budget of the card is used up")
        False -> None
      }
    }
  }
}

fn now() -> Int {
  let #(at, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  at
}

pub fn by_command(
  turn_id: String,
  found: Option(task_goals.CommandResult),
) -> Judged {
  let judged = fn(verdict, gaps, digest) {
    task_goals.Judged(
      turn_id:,
      verdict:,
      gaps:,
      evidence_digest: digest,
      command: found,
      judge_cost_micro: 0,
    )
  }
  case found {
    None ->
      judged(
        task_goals.CheckMissing,
        "the turn brought no result of the check command",
        "",
      )
    Some(command) -> {
      let code = int.to_string(command.exit_code)
      let digest = shared.digest([code, command.output])
      case command.exit_code {
        0 -> judged(task_goals.Passed, "", digest)
        _ ->
          judged(
            task_goals.Failed,
            "the check command exited with code " <> code,
            digest,
          )
      }
    }
  }
}

pub fn by_judge(
  run: Run,
  turn_id: String,
  answer: String,
  digest: String,
) -> Result(Result(Judged, Nil), Problem) {
  use reason <- result.map(spent_or_late(run))
  use <- bool.guard(reason != None, Error(Nil))
  let go_on = fn() {
    shared.get(run.board, run.task.task_id)
    |> result.map(fn(task) { task.status == tasks.Running })
    == Ok(True)
  }
  use judgement <- result.map(judge.ask(
    run.board.context,
    run.session_id,
    turn_id,
    run.goal.criterion,
    answer,
    go_on,
  ))
  let #(verdict, gaps) = case judgement.ruling {
    judge.Met -> #(task_goals.Passed, "")
    judge.NotMet(gaps) -> #(task_goals.Failed, gaps)
    judge.Unreadable -> #(
      task_goals.Unreadable,
      "the answer of the judge is not a verdict",
    )
    judge.Refused(reason) -> #(task_goals.JudgeFailed, reason)
  }
  task_goals.Judged(
    turn_id:,
    verdict:,
    gaps:,
    evidence_digest: digest,
    command: None,
    judge_cost_micro: judgement.cost_micro,
  )
}

pub fn message(goal: Goal, number: Int, judged: Judged) -> String {
  let gaps = "Gaps:\n" <> judged.gaps
  let evidence = case goal.check {
    task_goals.Judge -> gaps
    task_goals.Command(command) ->
      case judged.command {
        None -> gaps
        Some(found) ->
          "The check command `"
          <> command
          <> "` exited with code "
          <> int.to_string(found.exit_code)
          <> ". Its output:\n"
          <> found.output
      }
  }
  settle.clip(
    "Your result does not meet the goal yet. This is cycle "
      <> int.to_string(number)
      <> " of at most "
      <> int.to_string(goal.max_cycles)
      <> ". Continue the work and close the gaps.\n\nCriterion:\n"
      <> goal.criterion
      <> "\n\n"
      <> evidence,
    32_000,
  )
}
