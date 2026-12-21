import sandbox/domain.{Absent}
import sandbox/ports.{Driver}
import sandbox/sandbox_state/handler

fn state(name: String) {
  Driver(ensure: fn(_) { panic }, remove: fn(_) { panic }, state: fn(_) {
    Ok(Absent)
  })
  |> handler.handle(name)
}

pub fn state_comes_from_the_driver_test() {
  assert state("a") == Ok(Absent)
}

pub fn invalid_name_is_refused_test() {
  assert state("a b") == Error(handler.InvalidName)
}
