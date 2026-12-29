//// What a caller of the public functions is told when nothing was done.

import gleam/option.{None, Some}
import sandbox
import sandbox/domain
import sandbox/ports
import sandbox/support

pub fn a_name_that_is_no_name_is_refused_by_every_operation_test() -> Nil {
  let driver = support.world(domain.Running).driver
  let name = "No Name"
  let refused = Error(sandbox.InvalidName)
  let asked = sandbox.asked(image: Some(#("data", "a")), size: None)
  assert sandbox.start(driver, name:, allowed: None, asked:) == refused
  assert sandbox.fits(driver, name:, asked:) == refused
  assert sandbox.allow(driver, name:, allowed: None) == refused
  assert sandbox.stop(driver, name:) == refused
  assert sandbox.remove(driver, name:) == refused
  assert sandbox.state(driver, name:) == Error(sandbox.InvalidName)
  assert sandbox.run(driver, name:, command: "ls", seconds: 1)
    == Error(sandbox.InvalidName)
}

pub fn a_failure_of_the_driver_keeps_its_meaning_test() -> Nil {
  let lost = support.failing(ports.Unavailable("lost"))
  let no = support.failing(ports.Refused("no"))
  let asked = sandbox.asked(image: None, size: None)
  let name = "a-1"
  assert sandbox.start(lost, name:, allowed: None, asked:)
    == Error(sandbox.Unavailable("lost"))
  assert sandbox.allow(lost, name:, allowed: None)
    == Error(sandbox.Unavailable("lost"))
  assert sandbox.stop(no, name:) == Error(sandbox.Failed("no"))
  assert sandbox.remove(no, name:) == Error(sandbox.Failed("no"))
  assert sandbox.state(no, name:) == Error(sandbox.Failed("no"))
  assert sandbox.run(no, name:, command: "ls", seconds: 1)
    == Error(sandbox.Failed("no"))
}

pub fn a_command_that_cannot_run_is_refused_test() -> Nil {
  let driver = support.world(domain.Running).driver
  assert sandbox.run(driver, name: "a-1", command: "", seconds: 1)
    == Error(sandbox.InvalidCommand)
}

pub fn a_sandbox_of_another_image_or_size_is_refused_test() -> Nil {
  let driver =
    ports.Driver(..support.world(domain.Running).driver, made: fn(_) {
      Ok(Some(domain.Made(Some("data"), None)))
    })
  let other = sandbox.asked(image: Some(#("ops", "a")), size: None)
  let larger = sandbox.asked(image: None, size: Some(#("large", 4, 8)))
  assert sandbox.fits(driver, name: "a-1", asked: other)
    == Error(sandbox.OtherImage)
  assert sandbox.start(driver, name: "a-1", allowed: None, asked: larger)
    == Error(sandbox.OtherSize)
}
