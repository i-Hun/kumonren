import gleam/string
import sandbox/domain
import sandbox/ports
import sandbox/run_command/handler.{InvalidCommand}
import sandbox/support

fn run(text: String, seconds: Int) -> Result(domain.Output, handler.Refusal) {
  handler.handle(support.world(domain.Running).driver, "a-1", text:, seconds:)
}

pub fn command_reaches_the_driver_as_it_is_test() -> Nil {
  assert run(" echo 'a b' ", 5)
    == Ok(domain.Output(" echo 'a b' ", 0, domain.Exited, domain.Whole))
}

pub fn invalid_command_never_reaches_the_driver_test() -> Nil {
  assert run(" \n", 5) == Error(InvalidCommand(domain.EmptyCommand))
  assert run("a\u{0000}", 5) == Error(InvalidCommand(domain.NullCharacter))
  assert run("true", 0) == Error(InvalidCommand(domain.InvalidTimeout))
  assert run("true", domain.seconds_limit + 1)
    == Error(InvalidCommand(domain.InvalidTimeout))
  assert run(string.repeat("a", 100_001), 5)
    == Error(InvalidCommand(domain.CommandTooLong))
}

pub fn refusals_stay_typed_test() -> Nil {
  let driver = support.failing(ports.NotRunning)
  assert handler.handle(driver, "a/b", text: "true", seconds: 1)
    == Error(handler.InvalidName)
  assert handler.handle(driver, "a", text: "true", seconds: 1)
    == Error(handler.Driver(ports.NotRunning))
}
