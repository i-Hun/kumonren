//// What may be told of how a sandbox runs or ended: closed words, numbers and
//// times. What is not known stays unknown and is never zero. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string

/// The phase of a pod, one of the five of Kubernetes.
pub opaque type Phase {
  Phase(word: String)
}

/// A reason of Kubernetes from a fixed list, or `Other`.
pub opaque type Reason {
  Reason(word: String)
}

/// A moment that exists, as `2026-01-31T12:00:00Z`.
pub opaque type Time {
  Time(text: String)
}

/// One life of the sandbox. A start after a stop or a crash begins another.
pub type Instance {
  Instance(
    phase: Phase,
    reason: Option(Reason),
    restarts: Option(Int),
    container: Container,
    /// How the container ended before it was restarted in this instance.
    last_end: Option(End),
  )
}

pub type Container {
  Unreported
  Waiting(reason: Option(Reason))
  Alive(started_at: Option(Time))
  Ended(End)
}

pub type End {
  End(
    reason: Option(Reason),
    exit_code: Option(Int),
    signal: Option(Int),
    finished_at: Option(Time),
  )
}

const phases = ["Pending", "Running", "Succeeded", "Failed", "Unknown"]

/// The reasons of Kubernetes that are passed on as they are.
const reasons = [
  "Completed", "ContainerCannotRun", "ContainerCreating", "CrashLoopBackOff",
  "CreateContainerConfigError", "CreateContainerError", "DeadlineExceeded",
  "Error", "ErrImagePull", "Evicted", "ImagePullBackOff", "InvalidImageName",
  "NodeLost", "OOMKilled", "OutOfcpu", "OutOfmemory", "PodInitializing",
  "Preempting", "RunContainerError", "Shutdown", "StartError", "Terminated",
  "UnexpectedAdmissionError",
]

pub fn phase(word: String) -> Phase {
  case list.contains(phases, word) {
    True -> Phase(word)
    False -> Phase("Unknown")
  }
}

/// Anybody who runs a container can choose some of these words, so another one
/// is told only as `Other`.
pub fn reason(word: String) -> Reason {
  case list.contains(reasons, word) {
    True -> Reason(word)
    False -> Reason("Other")
  }
}

pub fn phase_word(phase: Phase) -> String {
  phase.word
}

pub fn reason_word(reason: Reason) -> String {
  reason.word
}

pub fn time_text(time: Time) -> String {
  time.text
}

pub fn time(text: String) -> Option(Time) {
  case string.to_graphemes(text) {
    [a, b, c, d, "-", e, f, "-", g, h, "T", i, j, ":", k, l, ":", m, n, "Z"] -> {
      let found = {
        use year <- result.try(number([a, b, c, d]))
        use month <- result.try(number([e, f]))
        use day <- result.try(number([g, h]))
        use hour <- result.try(number([i, j]))
        use minute <- result.try(number([k, l]))
        use second <- result.try(number([m, n]))
        let real =
          day >= 1
          && day <= days(year, month)
          && hour < 24
          && minute < 60
          && second < 61
        use <- bool.guard(!real, Error(NoMoment))
        Ok(Time(text))
      }
      option.from_result(found)
    }
    _ -> None
  }
}

type NoMoment {
  NoMoment
}

fn number(digits: List(String)) -> Result(Int, NoMoment) {
  let digit = fn(letter) { string.contains("0123456789", letter) }
  use <- bool.guard(!list.all(digits, digit), Error(NoMoment))
  int.parse(string.concat(digits)) |> result.replace_error(NoMoment)
}

/// 0 for a month that there is not.
fn days(year: Int, month: Int) -> Int {
  let leap = year % 4 == 0 && { year % 100 != 0 || year % 400 == 0 }
  case month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 -> 31
    4 | 6 | 9 | 11 -> 30
    2 if leap -> 29
    2 -> 28
    _ -> 0
  }
}
