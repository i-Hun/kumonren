import sandbox/ports.{Driver}
import sandbox/stop_sandbox/handler

fn stop(name: String, result) {
  Driver(ensure: fn(_) { panic }, remove: fn(_) { result }, state: fn(_) {
    panic
  })
  |> handler.handle(name)
}

pub fn sandbox_is_removed_test() {
  assert stop("a", Ok(Nil)) == Ok(Nil)
  assert stop("a", Error(ports.DriverUnavailable))
    == Error(handler.Driver(ports.DriverUnavailable))
}

pub fn invalid_name_is_refused_test() {
  assert stop("a/b", Ok(Nil)) == Error(handler.InvalidName)
}
