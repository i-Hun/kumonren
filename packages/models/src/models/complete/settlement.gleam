//// The settlement of a paid answer, tried again while the store cannot say
//// that it is kept.

import gleam/bool
import gleam/int
import models/ports

/// The pauses before a settlement is tried again, each up to twice as long by
/// chance, so that two that met in a deadlock do not meet again.
const pauses_ms = [50, 100, 200, 400, 800, 1600]

/// No try begins later than this after the first one.
const window_ms = 5000

/// The answer is paid. One that is left stays held at its maximum until a
/// replay of the saved answer or the operator settles it. While an old hub runs
/// beside this one a settlement can lose a deadlock (migration 0061). Settling is
/// idempotent, so it is safe to repeat.
pub fn settle(
  meter: ports.Meter,
  timer: ports.Timer,
  request_id: String,
  usage: ports.Usage,
) -> Result(Nil, ports.MeterError) {
  let until = timer.now_ms() + window_ms
  again(fn() { meter.settle(request_id, usage) }, timer, pauses_ms, until)
}

fn again(
  try: fn() -> Result(Nil, ports.MeterError),
  timer: ports.Timer,
  pauses: List(Int),
  until: Int,
) -> Result(Nil, ports.MeterError) {
  let settled = try()
  case settled == Error(ports.MeterUnavailable), pauses {
    True, [pause, ..rest] -> {
      let wait = pause + int.random(pause)
      use <- bool.guard(when: timer.now_ms() + wait > until, return: settled)
      timer.sleep(wait)
      again(try, timer, rest, until)
    }
    _, _ -> settled
  }
}
