//// Which plans can be carried out as a person would read them. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_calls/plan.{type Line}
import mcp_calls/value

/// Why a plan cannot be carried out as a person would read it.
pub type PlanProblem {
  /// All its lines together may wait for so many `minutes`, but a yes ends after
  /// `limit`.
  WaitsTooLong(minutes: Int, limit: Int)
  /// The line would make a call again and again that a person allows.
  RepeatsCallWithQuestion(line: Int)
  /// One mark in one line of it is wrong.
  WrongMark(line: Int, mark: String, problem: MarkProblem)
}

/// What is wrong with a mark.
pub type MarkProblem {
  InsideAnotherMark
  NotInArguments
  /// What anybody may write into a page must not choose a receiver.
  FromCallWithoutQuestion
  NotFromEarlierLine
}

/// For the model that wrote the plan.
pub fn plan_problem_to_string(problem: PlanProblem) -> String {
  case problem {
    WaitsTooLong(minutes:, limit:) ->
      "the plan may wait for "
      <> int.to_string(minutes)
      <> " minutes in all, which must be less than the "
      <> int.to_string(limit)
      <> " that a yes lasts"
    RepeatsCallWithQuestion(line:) ->
      at(line) <> "a call that a person allows is not made again and again"
    WrongMark(line:, mark:, problem:) ->
      at(line) <> mark <> " " <> mark_problem_to_string(problem)
  }
}

fn at(line: Int) -> String {
  "line " <> int.to_string(line) <> ": "
}

fn mark_problem_to_string(problem: MarkProblem) -> String {
  case problem {
    InsideAnotherMark -> "is a part of another mark"
    NotInArguments -> "does not stand in the arguments"
    FromCallWithoutQuestion ->
      "comes from a call that asks nobody. Read it before you make the plan and write it out, so that the person sees it"
    NotFromEarlierLine -> "must come from an earlier line"
  }
}

/// Whether a plan can be carried out as a person would read it. `asks` says which
/// tools ask a person. A yes lasts for so many minutes.
pub fn check(
  lines: List(Line),
  asks: fn(String) -> Bool,
  minutes: Int,
) -> Result(Nil, PlanProblem) {
  let waits = list.map(lines, minutes_of) |> int.sum
  use <- bool.guard(
    waits > 0 && waits >= minutes,
    Error(WaitsTooLong(minutes: waits, limit: minutes)),
  )
  let numbered = list.index_map(lines, fn(line, index) { #(index + 1, line) })
  use #(number, line) <- list.try_each(numbered)
  use <- bool.guard(
    line.wait != None && asks(line.tool),
    Error(RepeatsCallWithQuestion(line: number)),
  )
  use take <- list.try_each(line.takes)
  let bad = fn(problem) {
    Error(WrongMark(line: number, mark: take.mark, problem:))
  }
  let inside =
    list.any(line.takes, fn(other) {
      other.mark != take.mark && string.contains(other.mark, take.mark)
    })
  use <- bool.guard(inside, bad(InsideAnotherMark))
  use <- bool.guard(!holds(line.arguments, take.mark), bad(NotInArguments))
  case list.key_find(numbered, take.from) {
    Ok(source) if take.from < number ->
      case asks(line.tool) && !asks(source.tool) {
        True -> bad(FromCallWithoutQuestion)
        False -> Ok(Nil)
      }
    _ -> bad(NotFromEarlierLine)
  }
}

fn minutes_of(line: Line) -> Int {
  case line.wait {
    Some(wait) -> wait.minutes
    None -> 0
  }
}

fn holds(text: String, mark: String) -> Bool {
  case plan.fill(text, [#(mark, value.Text(""))]) {
    Ok(other) -> other != text
    Error(_) -> False
  }
}
