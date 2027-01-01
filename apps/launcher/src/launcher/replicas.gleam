//// One launcher of several works, the others wait beside it. What a launcher
//// shows to the operator and to the probes runs before it is its turn.

import exception
import ffi
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import launcher/config.{type Config}
import launcher/handover
import launcher/hosts
import metrics.{type Tally}
import sandbox_lease
import wisp

/// Why this launcher does not take part.
pub type Failure {
  NotListening(actor.StartError)
  StopNotTrapped(ffi.SignalFailure)
  NameTaken
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NotListening(error) -> string.inspect(error)
    StopNotTrapped(failure) -> ffi.signal_failure_to_string(failure)
    NameTaken -> "the launcher works already"
  }
}

const key = "open"

/// Kubernetes kills a launcher so long after its `drain_seconds`. See
/// deploy/helm/kumonren/templates/launcher.yaml.
const grace_seconds = 30

/// Counts a request until its answer is ready.
pub fn counted(tally: Tally, answer: fn() -> value) -> value {
  metrics.add(tally, key, 1)
  use <- exception.defer(fn() { metrics.add(tally, key, -1) })
  answer()
}

/// Returns when this launcher may work, and takes the name `working` for that.
/// Gives what the launcher before it has handed over. The caller has to live as
/// long as the launcher. `retire` ends what this launcher does to sandboxes
/// unasked.
pub fn stand(
  config: Config,
  tally: Tally,
  listener: fn(supervisor.Builder) -> supervisor.Builder,
  working: process.Name(Nil),
  book: hosts.Book,
  retire: fn() -> Nil,
) -> Result(List(hosts.Handed), Failure) {
  let listen = fn() {
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> listener
    |> supervisor.start
    |> result.map_error(NotListening)
  }
  let finish = fn(leave: fn() -> Nil) {
    ffi.on_sigterm(fn() {
      stop(tally, retire, leave, within_ms: config.drain_seconds * 1000)
    })
    |> result.map_error(StopNotTrapped)
  }
  use handed <- result.try(case config.election, config.driver {
    Some(config.Election(lease:, pod:)),
      config.Kubernetes(host:, port:, account:, namespace:, ..)
    -> {
      let stand =
        sandbox_lease.stand(
          host:,
          port:,
          account:,
          namespace:,
          lease:,
          pod:,
          now: fn() { time(ffi.wall_ms()) },
        )
      sandbox_lease.retire(stand)
      use _ <- result.try(listen())
      wisp.log_info("waiting for the lease " <> lease)
      let held =
        sandbox_lease.win(stand, fn() {
          wisp.log_error("the lease is lost")
          ffi.halt(1)
        })
      wisp.log_info("this launcher works now")
      finish(fn() { sandbox_lease.release(held, fn() { note(book, config) }) })
      |> result.replace(handover.from_text(sandbox_lease.note(held)))
    }
    None, config.Kubernetes(..)
    | None, config.OpenShell(..)
    | None, config.Ssh(..)
    | Some(config.Election(..)), config.OpenShell(..)
    | Some(config.Election(..)), config.Ssh(..)
    -> {
      use _ <- result.try(listen())
      finish(fn() { Nil }) |> result.replace([])
    }
  })
  process.register(process.self(), working)
  |> result.replace(handed)
  |> result.replace_error(NameTaken)
}

/// A command that runs keeps its connection, and new ones go to the next
/// launcher once `leave` is done. So do those of its sandbox, which needs the
/// list for them.
pub fn stop(
  tally: Tally,
  retire: fn() -> Nil,
  leave: fn() -> Nil,
  within_ms within_ms: Int,
) -> Nil {
  // Before the next launcher works: this one cannot see the commands there.
  retire()
  leave()
  metrics.until_zero(tally, key, within_ms:)
}

fn note(book: hosts.Book, config: Config) -> String {
  let until = ffi.wall_ms() + { config.drain_seconds + grace_seconds } * 1000
  case handover.to_text(hosts.running(book, until)) {
    Ok(text) -> text
    Error(handover.TooLong) -> {
      wisp.log_error("too many commands run: their sandboxes lose the network")
      ""
    }
  }
}

/// RFC 3339 with the six digits that Kubernetes wants.
pub fn time(unix_ms: Int) -> String {
  let digits =
    int.to_string(unix_ms % 1000) |> string.pad_start(to: 3, with: "0")
  let whole =
    timestamp.from_unix_seconds(unix_ms / 1000)
    |> timestamp.to_rfc3339(calendar.utc_offset)
  string.replace(whole, "Z", "." <> digits <> "000Z")
}
