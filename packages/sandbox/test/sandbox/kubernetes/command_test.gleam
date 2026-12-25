//// The way of a command into the pod and of its output back. The wrapper runs
//// for real: needs bash and coreutils.

import gleam/list
import gleam/result
import gleam/string
import gleam/uri
import sandbox/domain.{Output}
import sandbox/kubernetes/command.{Finished, Lost, More}
import shellout

const script = "../../deploy/sandbox/run-command.sh"

const proxy = "10.0.0.7:4750"

fn build(text: String) -> domain.Command {
  let assert Ok(command) = domain.command(text:, seconds: 5)
  command
}

/// Runs the wrapper with `sent` on standard input, which stays open after it
/// like the one of a pod.
fn run(text: String, sent: String) -> Result(String, #(Int, String)) {
  let arguments = command.arguments(build(text), proxy:, script:)
  let feed = "sent=\"$1\"; shift; { printf %s \"$sent\"; sleep 1; } | \"$@\""
  shellout.command(
    run: "bash",
    with: list.append(["-c", feed, "feed", sent], arguments),
    in: ".",
    opt: [],
  )
}

type NoOutput {
  NotRun(#(Int, String))
  Unreadable(domain.UnreadableOutput)
}

fn output(text: String) -> Result(domain.Output, NoOutput) {
  use printed <- result.try(run(text, text) |> result.map_error(NotRun))
  domain.read_output(printed) |> result.map_error(Unreadable)
}

pub fn command_arrives_as_it_is_test() -> Nil {
  assert output("printf '%s|' \"привет\" '$HOME' `echo \\\\`; exit 3")
    == Ok(Output("привет|$HOME|\\|", 3, domain.Exited, domain.Whole))
}

pub fn programs_learn_the_way_out_test() -> Nil {
  assert output("echo $HTTPS_PROXY $http_proxy; echo $NO_PROXY")
    == Ok(Output(
      "http://10.0.0.7:4750 http://10.0.0.7:4750\nlocalhost,127.0.0.1,::1\n",
      0,
      domain.Exited,
      domain.Whole,
    ))
}

pub fn trailing_newlines_survive_test() -> Nil {
  // The last line of the text is the length of the text that bash got.
  let text = "printf %s \"$BASH_EXECUTION_STRING\" | wc -c\n\n\n"
  assert output(text)
    == Ok(Output(
      string.inspect(string.length(text)) <> "\n",
      0,
      domain.Exited,
      domain.Whole,
    ))
}

pub fn long_command_fits_test() -> Nil {
  let text = "echo fine #" <> string.repeat("ж", 49_990)
  assert output(text) == Ok(Output("fine\n", 0, domain.Exited, domain.Whole))
}

pub fn half_a_command_never_runs_test() -> Nil {
  // The connection was lost in the middle. A part may mean something else.
  let assert Error(#(_, printed)) = run("echo ran; echo rest", "echo ran;")
  assert printed == ""
}

pub fn text_is_not_in_the_address_test() -> Nil {
  let query = command.query(build("echo secret + more"), proxy:)
  assert !string.contains(query, "secret")
  let assert Ok(fields) = uri.parse_query(query)
  let argument = fn(field: #(String, String)) {
    case field {
      #("command", value) -> Ok(value)
      _ -> Error(Nil)
    }
  }
  assert list.filter_map(fields, argument)
    == command.arguments(
      build("echo secret + more"),
      proxy:,
      script: "/usr/local/bin/run-command.sh",
    )
  assert list.key_find(fields, "container") == Ok("sandbox")
  assert list.key_find(fields, "stdin") == Ok("true")
}

pub fn standard_input_is_the_text_test() -> Nil {
  assert command.input(build("ls\n")) == <<0, "ls\n":utf8>>
}

pub fn frames_become_the_output_test() -> Nil {
  let success = <<3, "{\"metadata\":{},\"status\":\"Success\"}":utf8>>
  let read = fn(printed, frame) { command.read(printed, frame, limit: 5) }
  assert read(<<>>, <<1, "ab":utf8>>) == More(<<"ab":utf8>>)
  assert read(<<"ab":utf8>>, <<1, "cde":utf8>>) == More(<<"abcde":utf8>>)
  assert read(<<"ab":utf8>>, <<2, "errors":utf8>>) == More(<<"ab":utf8>>)
  // Kubernetes opens every channel with an empty frame.
  assert read(<<>>, <<1>>) == More(<<>>)
  assert read(<<"ab":utf8>>, <<3>>) == More(<<"ab":utf8>>)
  assert read(<<"ab":utf8>>, success) == Finished(<<"ab":utf8>>)
}

pub fn broken_run_is_lost_test() -> Nil {
  let read = fn(frame) { command.read(<<"abc":utf8>>, frame, limit: 5) }
  assert read(<<1, "def":utf8>>) == Lost
  assert read(<<3, "{\"status\":\"Failure\",\"message\":\"killed\"}":utf8>>)
    == Lost
  assert read(<<3, "nonsense":utf8>>) == Lost
}
