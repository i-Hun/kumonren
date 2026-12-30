//// Public entry for how a sandbox runs or ended. It holds fixed words, numbers
//// and times only: no output, command or message, so it may be shown to
//// whoever may see that the sandbox exists.

import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox
import sandbox/diagnose/book.{type Book}
import sandbox/domain.{type Container, type End, type Evidence, type Instance}
import sandbox/ports.{Driver}

/// The instances with an end that were seen before they were removed.
pub type History =
  Book

/// The state of one sandbox, its instance of now and the one before.
pub opaque type Report {
  Report(state: sandbox.State, now: Evidence, before: Option(Instance))
}

/// The same driver, which before a stop keeps an instance that shows how it, or
/// its container, ended. One that only runs leaves what was kept. Start the child before anybody uses the driver.
pub fn remembering(
  driver: sandbox.Driver,
) -> #(sandbox.Driver, History, ChildSpecification(Nil)) {
  let history = book.new()
  let driver =
    Driver(
      ..driver,
      stop: fn(name) {
        // What cannot be read is not kept; the stop goes on.
        case driver.diagnose(name) {
          Ok(domain.Seen(instance)) ->
            case shows_an_end(instance) {
              True -> book.keep(history, name, instance)
              False -> Nil
            }
          Ok(domain.NotRecorded) | Ok(domain.NoInstance) | Error(_) -> Nil
        }
        driver.stop(name)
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
    domain.Ended(_) -> True
    domain.Unreported | domain.Waiting(_) | domain.Alive(_) -> False
  }
  ended
  || instance.phase == "Succeeded"
  || instance.phase == "Failed"
  || option.is_some(instance.last_end)
}

pub fn read(
  driver: sandbox.Driver,
  history: History,
  name name: String,
) -> Result(Report, sandbox.Refusal) {
  use state <- result.try(sandbox.state(driver, name:))
  use name <- result.try(
    domain.name(name) |> result.replace_error(sandbox.InvalidName),
  )
  use now <- result.map(
    driver.diagnose(name)
    |> result.map_error(fn(error) {
      case error {
        ports.Unavailable(detail:) -> sandbox.Unavailable(detail)
        ports.NotRunning -> sandbox.NotRunning
        ports.Refused(detail:) -> sandbox.Failed(detail)
      }
    }),
  )
  Report(state:, now:, before: book.last(history, name))
}

/// `recorded` is false where the driver keeps no such evidence. A missing
/// `current` or `previous` means that there is none, not that all was well.
pub fn to_json(report: Report) -> Json {
  let #(recorded, current) = case report.now {
    domain.NotRecorded -> #(False, None)
    domain.NoInstance -> #(True, None)
    domain.Seen(instance) -> #(True, Some(instance))
  }
  json.object([
    #("state", json.string(state_name(report.state))),
    #("recorded", json.bool(recorded)),
    #("current", json.nullable(current, instance_json)),
    #("previous", json.nullable(report.before, instance_json)),
  ])
}

fn state_name(state: sandbox.State) -> String {
  case state {
    sandbox.Absent -> "absent"
    sandbox.Running -> "running"
    sandbox.Changing -> "changing"
    sandbox.Stopped -> "stopped"
    sandbox.Broken -> "broken"
  }
}

fn instance_json(instance: Instance) -> Json {
  json.object([
    #("phase", json.string(instance.phase)),
    #("reason", json.nullable(instance.reason, json.string)),
    #("restarts", json.int(instance.restarts)),
    #("container", container_json(instance.container)),
    #("last_end", json.nullable(instance.last_end, end_json)),
  ])
}

fn container_json(container: Container) -> Json {
  let tagged = fn(state, fields) {
    json.object([#("state", json.string(state)), ..fields])
  }
  case container {
    domain.Unreported -> tagged("unreported", [])
    domain.Waiting(reason) ->
      tagged("waiting", [#("reason", json.nullable(reason, json.string))])
    domain.Alive(started_at) ->
      tagged("running", [
        #("started_at", json.nullable(started_at, json.string)),
      ])
    domain.Ended(end) -> tagged("ended", [#("end", end_json(end))])
  }
}

fn end_json(end: End) -> Json {
  json.object([
    #("reason", json.nullable(end.reason, json.string)),
    #("exit_code", json.int(end.exit_code)),
    #("signal", json.nullable(end.signal, json.int)),
    #("finished_at", json.nullable(end.finished_at, json.string)),
  ])
}
