import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option
import gleam/string
import sandbox/domain
import sandbox/ports
import sandbox/ssh/driver as ssh
import sandbox/ssh/remote

/// A host that answers every line the same way and tells what it was sent.
fn host(
  answer: Result(#(Int, BitArray, BitArray), ssh.Unknown),
) -> #(ports.Driver, Subject(#(String, BitArray, Int))) {
  let sent = process.new_subject()
  let transport = fn(line, input, limit_ms) {
    process.send(sent, #(line, input, limit_ms))
    answer
  }
  #(ssh.driver(transport, root: "/srv/sandboxes"), sent)
}

fn said(text: String) -> Result(#(Int, BitArray, BitArray), ssh.Unknown) {
  Ok(#(0, bit_array.from_string(text), <<>>))
}

fn name() -> domain.Name {
  let assert Ok(name) = domain.name("a-1")
  name
}

fn command() -> domain.Command {
  let assert Ok(command) = domain.command(text: "echo it's", seconds: 5)
  command
}

pub fn states_are_read_from_the_host_test() -> Nil {
  let state = fn(text) { { host(said(text)).0 }.state(name()) }
  assert state("absent\n") == Ok(domain.Absent)
  assert state("running\n") == Ok(domain.Running)
  assert state("changing\n") == Ok(domain.Changing)
  assert state("stopped\n") == Ok(domain.Stopped)
  let assert Error(ports.Refused(_)) = state("half")
  Nil
}

pub fn a_command_goes_through_standard_input_test() -> Nil {
  let #(driver, sent) = host(said("it's\n\n0 0 0"))
  assert driver.run(name(), command())
    == Ok(domain.Output("it's\n", 0, domain.Exited, domain.Whole))
  let assert Ok(#(line, input, limit_ms)) = process.receive(sent, 0)
  assert input == <<"echo it's":utf8>>
  assert !string.contains(line, "echo it")
  assert string.contains(line, "'/srv/sandboxes' 'a-1' 'bash' '-c'")
  assert limit_ms == 35_000
}

pub fn a_command_that_did_not_run_is_told_from_one_that_may_have_test() -> Nil {
  let run = fn(answer) { { host(answer).0 }.run(name(), command()) }
  assert run(Ok(#(3, <<>>, <<>>))) == Error(ports.NotRunning)
  let lost = Error(ports.Unavailable("the command ended without a result"))
  // Killed by a stop, or cut off before the line with the result.
  assert run(Ok(#(137, <<>>, <<>>))) == lost
  assert run(said("half")) == lost
  assert run(Error(ssh.Unknown("no answer in time")))
    == Error(ports.Unavailable("no answer in time"))
  assert run(Ok(#(1, <<>>, <<"nsenter: no\n":utf8>>)))
    == Error(ports.Unavailable("nsenter: no"))
}

pub fn a_step_that_fails_tells_what_the_host_said_test() -> Nil {
  let #(driver, _) = host(Ok(#(1, <<>>, <<"no namespaces\n":utf8>>)))
  assert driver.start(name(), domain.Asked(option.None, option.None))
    == Error(ports.Refused("SSH host: no namespaces"))
  // A connection that broke may be tried again.
  let #(driver, _) = host(Ok(#(-1, <<>>, <<>>)))
  assert driver.stop(name())
    == Error(ports.Unavailable("the step ended without status"))
}

pub fn awake_lists_only_names_of_sandboxes_test() -> Nil {
  let #(driver, _) = host(said("a-1\nNot A Name\nb\n"))
  let assert Ok(names) = driver.awake()
  assert list.map(names, domain.value) == ["a-1", "b"]
}

/// The other host reads one line with a shell, so each word keeps its text.
pub fn every_word_of_a_line_is_quoted_test() -> Nil {
  assert remote.shell("echo \"$1\"", ["a'b; rm -rf /"])
    == "'sh' '-c' 'echo \"$1\"' 'kumonren' 'a'\\''b; rm -rf /'"
}
