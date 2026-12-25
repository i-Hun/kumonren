//// Real commands through the script of the image. Needs bash and coreutils.

import gleam/int
import gleam/string
import sandbox/domain.{Cut, Exited, Output, TimedOut, Whole}
import shellout

fn run(text: String, seconds: Int) -> domain.Output {
  let script = "../../deploy/sandbox/run-command.sh"
  let arguments = [
    int.to_string(seconds),
    int.to_string(domain.output_limit),
    text,
  ]
  let assert Ok(printed) =
    shellout.command(run: script, with: arguments, in: ".", opt: [])
  let assert Ok(output) = domain.read_output(printed)
  output
}

pub fn output_and_exit_code_come_back_test() -> Nil {
  assert run("echo out; echo err >&2; exit 2", 5)
    == Output(text: "out\nerr\n", exit_code: 2, ending: Exited, extent: Whole)
}

pub fn silent_failure_keeps_its_code_test() -> Nil {
  assert run("exit 2", 5)
    == Output(text: "", exit_code: 2, ending: Exited, extent: Whole)
}

pub fn hanging_command_is_stopped_test() -> Nil {
  let output = run("echo before; sleep 60", 1)
  assert output.ending == TimedOut
  assert output.text == "before\n"
}

pub fn endless_output_is_cut_test() -> Nil {
  let output = run("yes", 20)
  assert output.extent == Cut
  assert output.ending == Exited
  assert string.code_unit_size(output.text) == domain.output_limit
}

pub fn background_program_does_not_hold_the_answer_test() -> Nil {
  let output = run("sleep 30 & echo started", 20)
  assert output.text == "started\n"
  assert output.exit_code == 0
  assert output.ending == Exited
}

pub fn broken_bytes_do_not_break_the_answer_test() -> Nil {
  assert run("printf 'a\\xff\\x00b'", 5).text == "ab"
}
