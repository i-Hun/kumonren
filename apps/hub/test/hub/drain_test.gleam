import ffi
import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import hub/company
import hub/drain

fn started() -> drain.Open {
  let open = drain.new()
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(drain.supervised(open))
    |> supervisor.start
  open
}

pub fn a_stop_waits_for_the_open_requests_test() -> Nil {
  let open = started()
  let finish = process.new_subject()
  let answered = process.new_subject()
  process.spawn(fn() {
    use <- drain.counted(open)
    let own = process.new_subject()
    process.send(finish, own)
    let assert Ok(Nil) = process.receive(own, 5000)
    process.send(answered, Nil)
  })
  let assert Ok(own) = process.receive(finish, 1000)
  let stopped = process.new_subject()
  process.spawn(fn() {
    drain.wait(open, leaving_ms: 0, limit_ms: 60_000)
    process.send(stopped, Nil)
  })
  assert process.receive(stopped, 600) == Error(Nil)
  process.send(own, Nil)
  assert process.receive(answered, 1000) == Ok(Nil)
  assert process.receive(stopped, 1000) == Ok(Nil)
}

/// A request that crashed or never ends does not hold the stop for ever.
pub fn a_stop_has_an_end_test() -> Nil {
  let open = started()
  process.spawn_unlinked(fn() {
    use <- drain.counted(open)
    panic as "a request that crashes"
  })
  process.sleep(50)
  let began = ffi.monotonic_ms()
  drain.wait(open, leaving_ms: 0, limit_ms: 60_000)
  assert ffi.monotonic_ms() - began < 5000
  process.spawn(fn() { drain.counted(open, process.sleep_forever) })
  process.sleep(50)
  drain.wait(open, leaving_ms: 0, limit_ms: 300)
}

pub fn the_setting_is_seconds_test() -> Nil {
  let read = fn(value) { drain.read(fn(_) { value }) }
  assert read(None) == Ok(0)
  assert read(Some("")) == Ok(0)
  assert read(Some("630")) == Ok(630)
  assert read(Some("-1")) == Error(company.Invalid("KUMONREN_DRAIN_SECONDS"))
}
