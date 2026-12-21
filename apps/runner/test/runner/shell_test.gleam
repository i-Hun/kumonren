//// Real commands through the script of the image. Needs bash and coreutils.

import gleam/string
import runner/command.{Output}
import runner/shell

fn run(text: String, seconds: Int) -> command.Output {
  let assert Ok(command) = command.new(text:, seconds:)
  let script = "../../deploy/sandbox/run-command.sh"
  let assert Ok(output) = shell.run(script, ".", command)
  output
}

pub fn output_and_exit_code_come_back_test() {
  assert run("echo out; echo err >&2; exit 2", 5)
    == Output(text: "out\nerr\n", exit_code: 2, timed_out: False, cut: False)
}

pub fn silent_failure_keeps_its_code_test() {
  assert run("exit 2", 5)
    == Output(text: "", exit_code: 2, timed_out: False, cut: False)
}

pub fn hanging_command_is_stopped_test() {
  let output = run("echo before; sleep 60", 1)
  assert output.timed_out
  assert output.text == "before\n"
}

pub fn endless_output_is_cut_test() {
  let output = run("yes", 20)
  assert output.cut
  assert !output.timed_out
  assert string.code_unit_size(output.text) == command.output_limit
}

pub fn background_program_does_not_hold_the_answer_test() {
  let output = run("sleep 30 & echo started", 20)
  assert output.text == "started\n"
  assert output.exit_code == 0
  assert !output.timed_out
}

pub fn broken_bytes_do_not_break_the_answer_test() {
  assert run("printf 'a\\xff\\x00b'", 5).text == "ab"
}

pub fn token_is_not_in_the_environment_test() {
  assert run("printf \"[$SANDBOX_TOKEN]\"", 5).text == "[]"
}

pub fn missing_script_is_an_unknown_outcome_test() {
  let assert Ok(command) = command.new(text: "true", seconds: 1)
  let assert Error(shell.Broken(_)) = shell.run("./missing.sh", ".", command)
}
