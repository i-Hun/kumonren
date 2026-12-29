//// A fresh call namespace is committed before each group of provider reads.
//// Only this turn and this binding version can use its answers. The engine
//// neither chooses the namespace nor supplies the checks for the final step.

import change_github
import change_observation.{
  type Progress, type Step, Complete, Locate, More, Moved, Reader, Reviews, Runs,
  Target,
} as observation
import change_revision
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import hub/change_dispatch
import mcp_calls
import mcp_hub
import pog
import task_changes.{type Binding}

pub type Failure {
  Denied
  Unread(mcp_calls.Refusal)
  Broken
}

type State {
  Idle(state: String)
  Active(state: String, turn: String, version: Int, prefix: String, step: Step)
}

fn stored(text: String) -> Result(State, Failure) {
  case text {
    "{\"observation\":" <> _ -> {
      let decoder = {
        use prefix <- decode.field("observation", decode.string)
        use turn <- decode.field("turn", decode.string)
        use version <- decode.field("version", decode.int)
        use state <- decode.field("state", decode.string)
        use stage <- decode.field("stage", decode.string)
        let active = Active(state, turn, version, prefix, _)
        case stage {
          "locate" -> decode.success(active(Locate))
          "runs" -> decode.success(active(Runs))
          "reviews" -> {
            use checks <- decode.field(
              "checks",
              decode.list(change_revision.check()),
            )
            decode.success(active(Reviews(checks)))
          }
          _ -> decode.failure(Idle(state), "observation stage")
        }
      }
      json.parse(text, decoder) |> result.replace_error(Broken)
    }
    _ -> Ok(Idle(change_dispatch.visible(text)))
  }
}

pub fn visible(text: String) -> Result(String, Failure) {
  use record <- result.map(stored(text))
  record.state
}

fn prepare(
  progress: Progress,
  turn: String,
  version: Int,
) -> #(String, String) {
  case progress {
    Complete(state) | Moved(state) -> #(state, "")
    More(state, step) -> {
      let prefix =
        "observe-"
        <> bit_array.base16_encode(crypto.strong_random_bytes(16))
        <> "-"
      let stage = case step {
        Locate -> [#("stage", json.string("locate"))]
        Runs -> [#("stage", json.string("runs"))]
        Reviews(checks) -> [
          #("stage", json.string("reviews")),
          #("checks", change_revision.checks_json(checks)),
        ]
      }
      let text =
        json.object([
          #("observation", json.string(prefix)),
          #("turn", json.string(turn)),
          #("version", json.int(version)),
          #("state", json.string(state)),
          ..stage
        ])
        |> json.to_string
      #(text, prefix)
    }
  }
}

pub fn verify(
  db: pog.Connection,
  change: Binding,
  turn: String,
  start: Bool,
  proposed: String,
  route: fn(String) -> Result(String, mcp_hub.CallerRefusal),
) -> Result(#(String, String), Failure) {
  use pin <- result.try(
    change_github.pin(change.task, change.operation)
    |> result.replace_error(Denied),
  )
  let target = Target(change.task, change.operation, pin, turn)
  use before <- result.try(stored(change.state))
  use progress <- result.try(case start, before {
    True, Idle(..) | True, Active(..) ->
      observation.start(target, before.state) |> result.replace_error(Denied)
    False, Active(state, observer, version, prefix, step)
      if observer == turn && version == change.version
    -> {
      let read = fn(suffix, line) {
        recorded(db, turn, prefix <> suffix, line, route)
      }
      observation.next(target, state, step, Reader(read, fn(_) { Denied }))
    }
    False, Idle(..) | False, Active(..) -> Error(Denied)
  })
  use <- bool.guard(progress.state != proposed, Error(Denied))
  Ok(prepare(progress, turn, change.version + 1))
}

/// The answer of a finished call of this turn with exactly this line.
pub fn recorded(
  db: pog.Connection,
  turn: String,
  id: String,
  line: String,
  route: fn(String) -> Result(String, mcp_hub.CallerRefusal),
) -> Result(String, Failure) {
  use #(tool, args) <- result.try(
    mcp_calls.read_call(line) |> result.replace_error(Broken),
  )
  use route <- result.try(
    route(tool)
    |> result.map_error(fn(reason) {
      case reason {
        mcp_hub.TurnOver | mcp_hub.NotSignedIn -> Denied
        mcp_hub.Undecided -> Unread(mcp_calls.TryAgain)
        mcp_hub.Broken(detail) -> Unread(mcp_calls.Broken(detail))
      }
    }),
  )
  case mcp_calls.find_call(db, turn, id, tool, args, None, Some(route)) {
    Ok(mcp_calls.Finished(content)) ->
      observation.answer(content) |> result.replace_error(Denied)
    Ok(mcp_calls.Unfinished)
    | Ok(mcp_calls.New)
    | Ok(mcp_calls.Reused)
    | Ok(mcp_calls.TooMany) -> Error(Denied)
    Error(error) -> Error(Unread(error))
  }
}
