//// What the engine tells the operator and its probes. It has no database: it
//// can work while the hub answers its claims.

import engine/turn.{type End}
import gleam/dict.{type Dict}
import gleam/list
import metrics.{type Family, type Tally, Counter, Family, Gauge, Sample}

pub type Event {
  /// The hub answered a claim, with a turn or without one.
  HubAnswered
  /// It did not answer, or refused to give turns to this engine.
  ClaimFailed
  Began
  Ended(end: End)
}

const hub = "hub_up"

const running = "running"

const failures = "claim_errors"

const outcomes = [
  "answered", "handoff", "waiting", "failed", "claim_lost", "stopped",
  "unconfirmed",
]

fn outcome(end: End) -> String {
  case end {
    turn.Answered -> "answered"
    turn.Handoff -> "handoff"
    turn.Waiting -> "waiting"
    turn.Failed(_) -> "failed"
    turn.ClaimLost -> "claim_lost"
    turn.Stopped -> "stopped"
    turn.Unconfirmed -> "unconfirmed"
  }
}

pub fn note(tally: Tally, event: Event) -> Nil {
  case event {
    HubAnswered -> metrics.set(tally, hub, to: 1)
    ClaimFailed -> {
      metrics.set(tally, hub, to: 0)
      metrics.add(tally, failures, 1)
    }
    Began -> metrics.add(tally, running, 1)
    Ended(end) -> {
      metrics.add(tally, running, -1)
      metrics.add(tally, outcome(end), 1)
    }
  }
}

/// A draining engine takes no work, and one that the hub does not answer
/// cannot.
pub fn ready(counted: Dict(String, Int), draining: Bool) -> Bool {
  !draining && metrics.value(counted, hub) == 1
}

pub fn families(counted: Dict(String, Int)) -> List(Family) {
  [
    metrics.single(
      "kumonren_engine_hub_up",
      "Whether the hub answered the last claim.",
      Gauge,
      metrics.value(counted, hub),
    ),
    metrics.single(
      "kumonren_engine_turns_running",
      "Turns that this engine runs now.",
      Gauge,
      metrics.value(counted, running),
    ),
    Family(
      "kumonren_engine_turns_total",
      "Turns that this engine has given up, by how.",
      Counter,
      {
        use word <- list.map(outcomes)
        Sample([#("outcome", word)], metrics.value(counted, word))
      },
    ),
    metrics.single(
      "kumonren_engine_claim_errors_total",
      "Claims that got no turn and no empty answer.",
      Counter,
      metrics.value(counted, failures),
    ),
  ]
}
