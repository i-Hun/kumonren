import gleeunit
import otp_loop as a

pub fn main() {
  gleeunit.main()
}

fn model(context) {
  case context {
    a.Question -> Ok("READ atlas")
    a.Observed(_, code) -> Ok("FINAL " <> code)
  }
}

@external(erlang, "loop_ffi", "crash")
fn crash() -> Result(String, a.Failure)

pub fn isolation_test() {
  let h = a.start("815294")
  let assert a.Report(pid, "-", 0, Error(a.Denied)) =
    a.turn(h, a.Guest, model, 500)
  let assert a.Report(before, dead, 0, Error(a.Down)) =
    a.turn(h, a.Member, fn(_) { crash() }, 500)
  let assert a.Report(after, fresh, 1, Ok("815294")) =
    a.turn(h, a.Member, model, 500)
  assert pid == before && before == after && dead != fresh && fresh != pid
  a.stop(h)
}

@external(erlang, "timer", "sleep")
fn delay(ms: Int) -> SleepResult

pub type SleepResult

pub fn timeout_test() {
  let h = a.start("219841")
  let assert a.Report(pid, _, 0, Error(a.Timeout)) =
    a.turn(
      h,
      a.Member,
      fn(ctx) {
        let _ = delay(500)
        model(ctx)
      },
      30,
    )
  let assert a.Report(next, _, 1, Ok("219841")) =
    a.turn(h, a.Member, model, 500)
  assert pid == next
  a.stop(h)
}

pub fn strict_call_and_limit_test() {
  let h = a.start("129834")
  let assert a.Report(_, _, 0, Error(a.Invalid)) =
    a.turn(h, a.Member, fn(_) { Ok("READ atlas extra") }, 500)
  let assert a.Report(_, _, 0, Error(a.Invalid)) =
    a.turn(h, a.Member, fn(_) { Ok("READ orion") }, 500)
  let assert a.Report(_, _, 1, Error(a.Limit)) =
    a.turn(h, a.Member, fn(_) { Ok("READ atlas") }, 500)
  let assert a.Report(_, _, 1, Error(a.Invalid)) =
    a.turn(
      h,
      a.Member,
      fn(ctx) {
        case ctx {
          a.Question -> Ok("READ atlas")
          _ -> Ok("FINAL 000000")
        }
      },
      500,
    )
  a.stop(h)
}

pub fn expired_test() {
  let h = a.start("428311")
  let assert a.Report(_, "-", 0, Error(a.Timeout)) =
    a.turn(h, a.Member, model, 0)
  a.stop(h)
}
