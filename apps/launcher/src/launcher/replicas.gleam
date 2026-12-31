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

/// Counts a request until its answer is ready.
pub fn counted(tally: Tally, answer: fn() -> value) -> value {
  metrics.add(tally, key, 1)
  use <- exception.defer(fn() { metrics.add(tally, key, -1) })
  answer()
}

/// Returns when this launcher may work, and takes the name `working` for that.
/// The caller has to live as long as the launcher.
pub fn stand(
  config: Config,
  tally: Tally,
  listener: fn(supervisor.Builder) -> supervisor.Builder,
  working: process.Name(Nil),
) -> Result(Nil, Failure) {
  let listen = fn() {
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> listener
    |> supervisor.start
    |> result.map_error(NotListening)
  }
  // On a stop: a command that runs keeps its connection, and new ones go to the
  // next launcher.
  let finish = fn(leave: fn() -> Nil) {
    ffi.on_sigterm(fn() {
      leave()
      metrics.until_zero(tally, key, within_ms: config.drain_seconds * 1000)
    })
    |> result.map_error(StopNotTrapped)
  }
  use _ <- result.try(case config.election, config.driver {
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
      finish(fn() { sandbox_lease.release(held) })
    }
    None, config.Kubernetes(..)
    | None, config.OpenShell(..)
    | None, config.Ssh(..)
    | Some(config.Election(..)), config.OpenShell(..)
    | Some(config.Election(..)), config.Ssh(..)
    -> {
      use _ <- result.try(listen())
      finish(fn() { Nil })
    }
  })
  process.register(process.self(), working) |> result.replace_error(NameTaken)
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
