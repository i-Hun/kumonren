import sandbox/domain
import sandbox/ports.{Driver}
import sandbox/start_sandbox/handler.{Command}

fn start(name: String, secret: String) {
  Driver(
    ensure: fn(specification) {
      Ok("http://" <> domain.value(specification.name))
    },
    remove: fn(_) { panic },
    state: fn(_) { panic },
  )
  |> handler.handle(secret, Command(name:, keeps_work: True))
}

pub fn repeated_start_gives_the_same_answer_test() {
  let assert Ok(first) = start("a-1", "secret")
  assert first.address == "http://a-1"
  assert start("a-1", "secret") == Ok(first)
}

pub fn token_belongs_to_one_sandbox_test() {
  let assert Ok(one) = start("a-1", "secret")
  let assert Ok(two) = start("a-2", "secret")
  let assert Ok(other) = start("a-1", "other secret")
  assert one.token != two.token
  assert one.token != other.token
}

pub fn name_cannot_reach_another_container_test() {
  let refused = fn(name) { start(name, "s") == Error(handler.InvalidName) }
  assert refused("")
  assert refused("../a")
  assert refused("a?force=true")
  assert refused("a/b")
  assert refused("-a")
  assert refused("A")
  assert refused("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
}

pub fn driver_error_stays_typed_test() {
  let driver =
    Driver(
      ensure: fn(_) { Error(ports.ImageMissing) },
      remove: fn(_) { panic },
      state: fn(_) { panic },
    )
  assert handler.handle(driver, "s", Command("a", True))
    == Error(handler.Driver(ports.ImageMissing))
}
