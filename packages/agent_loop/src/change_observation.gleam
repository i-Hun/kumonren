//// The engine makes these reads; the Hub independently derives the same state
//// from its own finished call records. No PR number or evidence comes from a save.

import change_evidence
import change_github.{type Pin, type Problem, Pull} as github
import change_revision.{type Check, type Revision, Evidence} as revision
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result

pub const pending = "{\"pending\":true}"

pub type Target {
  Target(task: String, operation: String, pin: Pin, turn: String)
}

pub type Step {
  Locate
  Runs
  Reviews(checks: List(Check))
}

pub type Progress {
  More(state: String, step: Step)
  Complete(state: String)
  Moved(state: String)
}

pub type Reader(error) {
  Reader(
    read: fn(String, String) -> Result(String, error),
    reject: fn(Problem) -> error,
  )
}

pub fn answer(content: String) -> Result(String, Problem) {
  let decoder = {
    use answer <- decode.field("answer", decode.string)
    use partial <- decode.optional_field("left_out", False, decode.bool)
    decode.success(#(answer, partial))
  }
  case json.parse(content, decoder) {
    Ok(#(text, False)) -> Ok(text)
    _ -> Error(github.Incomplete)
  }
}

fn reading(target: Target, rev: Revision) -> String {
  revision.encode(
    target.task,
    target.operation,
    target.pin,
    rev,
    target.turn,
    None,
  )
}

pub fn start(target: Target, state: String) -> Result(Progress, Problem) {
  case state, target.pin.pull {
    "", 0 -> Error(github.Refused)
    "", _ | "{\"pending\":true}", 0 -> Ok(More(state, Locate))
    _, _ -> {
      use rev <- result.map(revision.withdraw(target.pin, state))
      More(reading(target, rev), Locate)
    }
  }
}

pub fn next(
  target: Target,
  state: String,
  step: Step,
  reader: Reader(e),
) -> Result(Progress, e) {
  let pin = target.pin
  let reject = reader.reject
  let current = fn() {
    revision.reading(pin, state, target.turn) |> result.map_error(reject)
  }
  case step {
    Locate -> {
      use repo <- result.try(reader.read("repo", github.search(pin)))
      use Nil <- result.try(
        github.repository(pin, repo) |> result.map_error(reject),
      )
      use rev <- result.try(case state {
        "" -> Ok(revision.first(pin.pull, pin))
        "{\"pending\":true}" -> {
          use found <- result.try(reader.read("lookup", github.lookup(pin)))
          use pull <- result.map(
            github.discover(pin, found) |> result.map_error(reject),
          )
          revision.first(pull.number, pin)
        }
        _ -> current()
      })
      use pull <- result.try(detail(reader, pin, rev.number))
      use <- bool.guard(
        { state == pending || state == "" } && pull.head != pin.head,
        Error(reject(github.Mismatch)),
      )
      let now = case pull.head == rev.head {
        True -> rev
        False -> revision.advance(rev, pull.head)
      }
      Ok(More(reading(target, now), Runs))
    }
    Runs -> {
      use rev <- result.try(current())
      use runs <- result.try(reader.read("runs", github.actions(pin)))
      let pull = Pull(rev.number, rev.head)
      use #(checks, excluded) <- result.map(
        change_evidence.checks(pin, pull, rev, runs) |> result.map_error(reject),
      )
      // Keep run history even if the reviews fail or the final head moves.
      let seen = revision.finish(rev, excluded, Evidence(checks, []))
      More(reading(target, seen), Reviews(checks))
    }
    Reviews(checks) -> {
      use rev <- result.try(current())
      use reviews <- result.try(reader.read(
        "reviews",
        github.read_pull(pin, rev.number, "get_reviews"),
      ))
      let pull = Pull(rev.number, rev.head)
      use feedback <- result.try(
        change_evidence.feedback(pin, pull, reviews) |> result.map_error(reject),
      )
      use after <- result.map(detail(reader, pin, rev.number))
      case pull == after {
        False -> Moved(reading(target, revision.advance(rev, after.head)))
        True ->
          Complete(revision.encode(
            target.task,
            target.operation,
            pin,
            rev,
            target.turn,
            Some(Evidence(checks, feedback)),
          ))
      }
    }
  }
}

fn detail(reader: Reader(e), pin: Pin, number: Int) -> Result(github.Pull, e) {
  use text <- result.try(reader.read(
    "detail",
    github.read_pull(pin, number, "get"),
  ))
  github.detail(pin, number, text) |> result.map_error(reader.reject)
}
