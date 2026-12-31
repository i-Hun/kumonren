//// Public entry for how a sandbox runs or ended. It holds fixed words, numbers
//// and times only: no output, command or message, so it may be shown to
//// whoever may see that the sandbox exists.

import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox
import sandbox/diagnose/book.{type Book, Kept}
import sandbox/domain
import sandbox/ports.{Driver}
import sandbox/words.{type Instance}
import sandbox_report.{type Report}

/// The instances with an end that were seen before they were removed.
pub type History =
  Book

/// The same driver, which before a stop keeps an instance that shows how it, or
/// its container, ended. A stop that fails keeps nothing, and one that only runs
/// leaves what was kept. Start the child before anybody uses the driver.
pub fn remembering(
  driver: sandbox.Driver,
) -> #(sandbox.Driver, History, ChildSpecification(Nil)) {
  let history = book.new()
  let driver =
    Driver(
      ..driver,
      stop: fn(name) {
        let mark = book.mark(history, name)
        // What cannot be read is not kept; the stop goes on.
        let before = driver.diagnose(name)
        use Nil <- result.map(driver.stop(name))
        case before {
          Ok(domain.Look(evidence: domain.Seen(uid, instance), ..)) ->
            case shows_an_end(instance) {
              True -> book.keep(history, name, Kept(uid, instance), since: mark)
              False -> Nil
            }
          Ok(domain.Look(evidence: domain.NotRecorded, ..))
          | Ok(domain.Look(evidence: domain.NoInstance, ..))
          | Error(_) -> Nil
        }
      },
      remove: fn(name) {
        use Nil <- result.map(driver.remove(name))
        book.forget(history, name)
      },
    )
  #(driver, history, book.supervised(history))
}

fn shows_an_end(instance: Instance) -> Bool {
  let ended = case instance.container {
    words.Ended(_) -> True
    words.Unreported | words.Waiting(_) | words.Alive(_) -> False
  }
  let phase = words.phase_word(instance.phase)
  ended
  || phase == "Succeeded"
  || phase == "Failed"
  || option.is_some(instance.last_end)
}

/// The state and the instance of now, as one look saw them, and the one before.
pub fn read(
  driver: sandbox.Driver,
  history: History,
  name name: String,
) -> Result(Report, sandbox.Refusal) {
  use name <- result.try(
    domain.name(name) |> result.replace_error(sandbox.InvalidName),
  )
  use look <- result.map(
    driver.diagnose(name)
    |> result.map_error(fn(error) {
      case error {
        ports.Unavailable(detail:) -> sandbox.Unavailable(detail)
        ports.NotRunning -> sandbox.NotRunning
        ports.Refused(detail:) -> sandbox.Failed(detail)
      }
    }),
  )
  let #(recorded, uid, current) = case look.evidence {
    domain.NotRecorded -> #(False, "", None)
    domain.NoInstance -> #(True, "", None)
    domain.Seen(uid, instance) -> #(True, uid, Some(instance))
  }
  // One that a stop has not taken away yet is not its own predecessor.
  let previous = case book.last(history, name) {
    Some(Kept(uid: kept, ..)) if kept == uid && uid != "" -> None
    Some(Kept(instance:, ..)) -> Some(instance)
    None -> None
  }
  sandbox_report.Report(state: look.state, recorded:, current:, previous:)
}

pub fn to_json(report: Report) -> Json {
  sandbox_report.to_json(report)
}
