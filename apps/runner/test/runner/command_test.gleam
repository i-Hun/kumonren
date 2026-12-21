import gleam/string
import runner/command.{Output}

pub fn command_has_limits_test() {
  let refused = fn(text, seconds) {
    let assert Error(invalid) = command.new(text:, seconds:)
    invalid
  }
  assert refused(" ", 1) == command.EmptyCommand
  assert refused("a\u{0000}", 1) == command.NullCharacter
  assert refused("ls", 0) == command.InvalidTimeout
  assert refused("ls", command.seconds_limit + 1) == command.InvalidTimeout
  assert refused(string.repeat("a", 100_001), 1) == command.CommandTooLong
}

pub fn result_line_is_the_last_one_test() {
  assert command.read("1 0 0\nend\n137 1 0")
    == Ok(Output(
      text: "1 0 0\nend",
      exit_code: 137,
      timed_out: True,
      cut: False,
    ))
  assert command.read("no result") == Error(Nil)
}
