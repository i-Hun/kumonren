//// The process that keeps the ledger, and another one that looks for idle
//// sandboxes. Every command asks the ledger first, so a stop and a command
//// cannot meet: either the command is counted and the stop does not happen, or
//// the command is refused before it ran and the caller starts the sandbox again.
////
//// The ledger is in memory. After a restart every sandbox counts as busy for as
//// long as a command may take, because one of them may still run.

import ffi
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver, type DriverError, Driver}
import sandbox/stop_idle/handler.{Claimed, Door, InUse}
import sandbox/stop_idle/ledger.{type Ledger, type NoEntry, BeingStopped}

/// The name of the process that keeps the ledger.
pub opaque type Watch {
  Watch(name: process.Name(Message))
}

type Message {
  Need(Name)
  Starting(Name)
  Begin(Name, latest_ms: Int, reply: Subject(Result(Int, NoEntry)))
  Finish(Name, Int)
  AskStop(Name, reply: Subject(Stop))
  Claim(Name, reply: Subject(handler.Claim))
  Release
  Retire(reply: Subject(Stop))
}

/// Whether the look for idle sandboxes is stopping one just now.
type Stop {
  UnderWay
  NoStop
}

/// What one look did: each sandbox that it tried to stop, or why it could not
/// look.
pub type Report =
  Result(List(#(Name, Result(Nil, DriverError))), DriverError)

/// The ledger answers at once. Longer means a defect.
const answer_ms = 5000

/// Added to the time of a command. More than every driver adds itself.
const spare_ms = 60_000

/// How long `retire` waits for a stop under way, and how often it asks.
const retire_ms = 10_000

const retire_look_ms = 50

/// How long a start may take. Until then nobody expects a command.
const start_ms = 90_000

/// Makes an atom, so call it once for a driver and never in a loop.
pub fn new() -> Watch {
  Watch(process.new_name("sandbox_watch"))
}

/// The same driver, but everything that uses a sandbox is counted.
pub fn counted(watch: Watch, driver: Driver) -> Driver {
  let starting = fn(name) { process.send(inbox(watch), Starting(name)) }
  Driver(
    ..driver,
    state: fn(name) {
      case process.call(inbox(watch), answer_ms, AskStop(name, _)) {
        // So a start waits for the end of this stop.
        UnderWay -> Ok(domain.Changing)
        NoStop -> driver.state(name)
      }
    },
    need: fn(name) { process.send(inbox(watch), Need(name)) },
    create: fn(name, allowed, asked) {
      starting(name)
      driver.create(name, allowed, asked)
    },
    start: fn(name, asked) {
      starting(name)
      driver.start(name, asked)
    },
    run: fn(name, command) {
      let latest_ms = domain.seconds(command) * 1000 + spare_ms
      case process.call(inbox(watch), answer_ms, Begin(name, latest_ms, _)) {
        Error(BeingStopped(_)) -> Error(ports.NotRunning)
        Ok(number) -> {
          let outcome = driver.run(name, command)
          case outcome {
            // It may still run, so it counts until its time is over.
            Error(ports.Unavailable(_)) -> Nil
            Ok(_) | Error(ports.NotRunning) | Error(ports.Refused(_)) ->
              process.send(inbox(watch), Finish(name, number))
          }
          outcome
        }
      }
    },
  )
}

/// Give it the plain driver, not the one from `counted`.
pub fn supervised(
  watch: Watch,
  driver: Driver,
  idle_ms idle_ms: Int,
  every_ms every_ms: Int,
  report report: fn(Report) -> Nil,
) -> ChildSpecification(Nil) {
  use <- supervision.worker
  start(watch, driver, idle_ms:, every_ms:, report:)
}

/// Stops what was idle for so many seconds. Returns the driver that counts, the
/// child to supervise, and `retire` of it.
pub fn stopping(
  driver: Driver,
  after_seconds after_seconds: Int,
  report report: fn(Report) -> Nil,
) -> #(Driver, ChildSpecification(Nil), fn() -> Nil) {
  let watch = new()
  let idle_ms = after_seconds * 1000
  let every_ms = int.clamp(idle_ms / 4, min: 1000, max: 60_000)
  let child = supervised(watch, driver, idle_ms:, every_ms:, report:)
  #(counted(watch, driver), child, fn() { retire(watch) })
}

/// Stops no idle sandbox any more, and returns when a stop that had begun is
/// over, so that it cannot hit what the next launcher has started. Commands are
/// counted as before.
pub fn retire(watch: Watch) -> Nil {
  retire_within(watch, retire_ms)
}

fn retire_within(watch: Watch, left_ms: Int) -> Nil {
  case process.named(watch.name) {
    // The launcher stops before it has begun.
    Error(Nil) -> Nil
    Ok(_) ->
      case process.call(inbox(watch), answer_ms, Retire), left_ms > 0 {
        NoStop, _ | UnderWay, False -> Nil
        UnderWay, True -> {
          process.sleep(retire_look_ms)
          retire_within(watch, left_ms - retire_look_ms)
        }
      }
  }
}

/// Linked to the caller, together with the process that looks for idle
/// sandboxes.
pub fn start(
  watch: Watch,
  driver: Driver,
  idle_ms idle_ms: Int,
  every_ms every_ms: Int,
  report report: fn(Report) -> Nil,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(_) {
    let door =
      Door(
        claim: fn(name) {
          process.call(inbox(watch), answer_ms, Claim(name, _))
        },
        release: fn() { process.send(inbox(watch), Release) },
      )
    // The two are linked: without one the other starts anew too, so no claim
    // stays without the stop that made it.
    process.spawn(fn() { look(driver, door, every_ms, report) })
    let longest_ms = domain.seconds_limit * 1000 + spare_ms
    ledger.new(idle_ms:, longest_ms:, now: ffi.monotonic_ms())
    |> actor.initialised
    |> Ok
  })
  |> actor.named(watch.name)
  |> actor.on_message(fn(book, message) {
    actor.continue(answer(book, message, ffi.monotonic_ms()))
  })
  |> actor.start
}

fn look(
  driver: Driver,
  door: handler.Door,
  every_ms: Int,
  report: fn(Report) -> Nil,
) -> Nil {
  process.sleep(every_ms)
  report(handler.handle(driver, door))
  look(driver, door, every_ms, report)
}

fn answer(book: Ledger, message: Message, now: Int) -> Ledger {
  case message {
    Need(name) -> ledger.need(book, name, until: now)
    Starting(name) -> ledger.starting(book, name, until: now + start_ms)
    Begin(name, latest_ms:, reply:) ->
      case ledger.begin(book, name, latest: now + latest_ms) {
        Ok(#(book, number)) -> {
          process.send(reply, Ok(number))
          book
        }
        Error(BeingStopped(_) as reason) -> {
          process.send(reply, Error(reason))
          book
        }
      }
    Finish(name, number) -> ledger.finish(book, name, number, now:)
    AskStop(name, reply:) -> {
      process.send(reply, case ledger.is_stopping(book, name) {
        True -> UnderWay
        False -> NoStop
      })
      book
    }
    Claim(name, reply:) ->
      case ledger.claim(book, name, now:) {
        Ok(book) -> {
          process.send(reply, Claimed)
          book
        }
        Error(_) -> {
          process.send(reply, InUse)
          book
        }
      }
    Release -> ledger.release(book)
    Retire(reply:) -> {
      process.send(reply, case ledger.is_busy(book) {
        True -> UnderWay
        False -> NoStop
      })
      ledger.retire(book)
    }
  }
}

fn inbox(watch: Watch) -> Subject(Message) {
  process.named_subject(watch.name)
}
