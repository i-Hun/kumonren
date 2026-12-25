//// The second public file of the mcp_calls module: lists of calls, and plans, whose
//// lines go one at a time. The refusals of `mcp_calls` hold here too.

import gleam/result
import mcp_calls
import mcp_calls/keep_plan/handler as keep_plan
import mcp_calls/keep_plan/postgres
import mcp_calls/plan
import mcp_calls/ports
import pog

/// A line of a list of calls. In a plan it may take values from the answers of
/// earlier lines and say what its own answer must hold.
pub type Line =
  plan.Line

/// Which line of a list is no call.
pub type UnreadableLine =
  plan.UnreadableLine

pub const unreadable_line_to_string = plan.unreadable_line_to_string

/// Reads a list of calls, one on each line that is not blank, each as
/// `mcp_calls.read_call`
/// does.
pub fn read_lines(text: String) -> Result(List(Line), UnreadableLine) {
  plan.read(text)
}

/// Whether the lines depend on each other. Then they go one at a time.
pub fn is_plan(lines: List(Line)) -> Bool {
  plan.is_plan(lines)
}

/// Why a plan cannot be made.
pub type PlanProblem =
  plan.PlanProblem

pub const plan_problem_to_string = plan.plan_problem_to_string

/// Says whether a plan can be made. `asks` tells which tools ask a person.
pub fn check_plan(
  lines: List(Line),
  asks asks: fn(String) -> Bool,
) -> Result(Nil, PlanProblem) {
  plan.check(lines, asks)
}

/// What a person reads of a line: the call, where its values come from and what
/// it expects.
pub fn show_line(line: Line) -> String {
  plan.show(line)
}

/// Keeps a plan before its first line goes.
pub fn keep_plan(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  lines lines: List(Line),
) -> Result(Nil, mcp_calls.Refusal) {
  keep_plan.keep(postgres.steps(db), turn_id, list_id, lines)
  |> result.map_error(refusal)
}

/// What may be done now with a line, whose `text` is the one of the file.
pub type NextLine {
  /// It belongs to no plan.
  Free
  /// It may go with these arguments, every value in its place.
  Go(arguments: String)
  /// It may not go any more.
  Stopped(why: String)
}

/// Decides that. The same line gives the same arguments.
pub fn next_line(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
) -> Result(NextLine, mcp_calls.Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.next(postgres.steps(db), _, text)
  |> result.map(fn(next) {
    case next {
      keep_plan.Free -> Free
      keep_plan.Go(arguments:) -> Go(arguments:)
      keep_plan.Stopped(why:) -> Stopped(why:)
    }
  })
  |> result.map_error(refusal)
}

/// What an answer does not hold, although the line expects it.
pub type Unmet =
  plan.Unmet

pub const unmet_to_string = plan.unmet_to_string

/// Ends a line with the answer of its tool, so that the next one may go. The inner
/// error says what the answer does not hold, and then none may.
pub fn finish_line(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
  answer answer: String,
) -> Result(Result(Nil, Unmet), mcp_calls.Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.finish(postgres.steps(db), _, text, answer)
  |> result.map_error(refusal)
}

fn refusal(error: ports.StoreError) -> mcp_calls.Refusal {
  case error {
    ports.StoreUnavailable -> mcp_calls.TryAgain
    ports.StoreDefect(detail:) -> mcp_calls.Broken(detail:)
  }
}
