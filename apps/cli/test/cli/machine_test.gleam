import cli/command
import cli/exit
import cli/machine
import cli/machine_command as local
import cli/run
import cli/workspace_test
import ffi
import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/string
import simplifile as fs

pub fn even_loopback_needs_https_and_no_url_credentials_test() -> Nil {
  use url <- list.each([
    "http://localhost", "http://127.0.0.1", "https://a:b@localhost",
    "https://localhost?key=value", "https://localhost#where",
  ])
  let assert Ok(parsed) = command.parse(["machine", url])
  assert run.run(parsed) == exit.Usage
}

fn challenge(prompt: String) -> String {
  let assert Ok(#(_, tail)) = string.split_once(prompt, "\nType ")
  let assert Ok(#(code, "")) = string.split_once(tail, " to continue: ")
  assert string.code_unit_size(code) == 8
  code
}

fn answer(prompt: String, reply: local.Reply) -> local.Reply {
  case prompt {
    "Type yes to run: " -> reply
    _ -> {
      let code = challenge(prompt)
      local.Answer(<<code:utf8, 10>>)
    }
  }
}

fn yes(prompt: String) -> local.Reply {
  answer(prompt, local.Answer(<<"yes\n":utf8>>))
}

pub fn prompt_preserves_every_byte_but_cannot_move_the_cursor_test() -> Nil {
  let command = "printf 'a\\x1B\u{1b}\n\r\t\"\u{7f}\u{202e}é'"
  let assert local.Known(text, True) =
    local.respond(command, local.deadline(5000), fn(prompt) {
      case prompt {
        "Type yes to run: " -> yes(prompt)
        _ -> {
          assert string.contains(
            prompt,
            "\n\"printf 'a\\x5Cx1B\\x1B\\x0A\\x0D\\x09\\x22\\x7F\\xE2\\x80\\xAE\\xC3\\xA9'\"\n",
          )
          yes(prompt)
        }
      }
    })
  assert text == "Exit status: 0\na\\x1B\u{1b}\n\r\t\"\u{7f}\u{202e}é"
}

pub fn a_bare_yes_cannot_approve_a_new_prompt_test() -> Nil {
  let reply =
    local.respond("printf unsafe", local.deadline(5000), fn(_) {
      local.Answer(<<"yes\n":utf8>>)
    })
  assert reply == local.Known("Refused locally.", True)
}

pub fn only_a_fresh_literal_yes_runs_with_no_input_and_a_clean_environment_test() -> Nil {
  use root <- workspace_test.project
  let marker = root <> "/marker"
  let command =
    "printf run >> '"
    <> marker
    <> "'; read line || printf closed; printf '%s' \"${HOME-unset}\" >&2; exit 17"
  let deadline = local.deadline(5000)
  let outcome = local.respond(command, deadline, yes)
  assert outcome == local.Known("Exit status: 17\nclosedunset", True)
  list.each(
    [
      local.NoAnswer,
      local.Answer(<<>>),
      local.Answer(<<"yes":utf8>>),
      local.Answer(<<"no\n":utf8>>),
      local.Answer(<<"Yes\n":utf8>>),
      local.Answer(<<"yes \n":utf8>>),
      local.Answer(<<"yes\nyes\n":utf8>>),
    ],
    fn(reply) {
      let assert local.Known(text, _) =
        local.respond(command, deadline, answer(_, reply))
      assert string.starts_with(text, "Refused locally")
    },
  )
  let expired = local.respond(command, local.deadline(-1), yes)
  assert expired == local.Known("Refused locally: expired.", False)
  assert fs.read(marker) == Ok("run")
}

pub fn suspend_at_the_prompt_cannot_extend_consent_test() -> Nil {
  use root <- workspace_test.project
  let marker = root <> "/late"
  let before = local.deadline(110_000)
  // Resume 125s later, with Linux's monotonic clock still at the prompt.
  let resumed = local.Deadline(..before, wall: before.wall - 125_000)
  assert resumed.monotonic > ffi.monotonic_ms()
  let outcome = local.respond("touch '" <> marker <> "'", resumed, yes)
  assert fs.read(marker) == Error(fs.Enoent)
  assert outcome == local.Known("Refused locally: expired.", False)
}

pub fn a_command_that_the_settings_allow_is_shown_and_runs_without_a_code_test() -> Nil {
  use root <- workspace_test.project
  let marker = root <> "/marker"
  let command = "printf \u{1b}run | tee '" <> marker <> "'"
  let shown = process.new_subject()
  let show = fn(text) {
    process.send(shown, #(text, fs.read(marker)))
    Ok(Nil)
  }
  assert local.run(command, local.deadline(5000), show)
    == local.Known("Exit status: 0\n\u{1b}run", True)
  // The person sees it before it starts, with nothing that moves the cursor.
  let assert Ok(#(text, Error(fs.Enoent))) = process.receive(shown, 0)
  assert string.contains(text, "\"printf \\x1Brun | tee")
  assert !string.contains(text, " to continue: ")

  let assert Ok(Nil) = fs.delete(marker)
  let refused = fn(outcome) {
    let assert local.Known("Refused locally" <> _, False) = outcome
    assert fs.read(marker) == Error(fs.Enoent)
    Nil
  }
  refused(local.run(command, local.deadline(-1), show))
  refused(local.run(command, local.deadline(5000), fn(_) { Error(Nil) }))
}

pub fn only_an_explicit_no_question_skips_the_terminal_test() -> Nil {
  let id = string.repeat("a", 32)
  let read = fn(more) {
    let body = "{\"id\":\"" <> id <> "\",\"command\":\"pwd\"" <> more <> "}"
    machine.proposal(<<body:utf8>>)
  }
  assert read("") == Ok(#(id, "pwd", True))
  assert read(",\"confirm\":true") == Ok(#(id, "pwd", True))
  assert read(",\"confirm\":false") == Ok(#(id, "pwd", False))
  let assert Error(_) = read(",\"confirm\":\"no\"")
  Nil
}

pub fn lost_workers_stop_polling_without_reporting_a_completion_test() -> Nil {
  let sent = process.new_subject()
  let post = fn(body) {
    process.send(sent, body)
    Ok(#(204, [], <<>>))
  }
  let died =
    local.supervise(local.deadline(5000), fn() {
      process.kill(process.self())
      process.receive_forever(process.new_subject())
    })
  let timed_out =
    local.supervise(local.deadline(200), fn() {
      process.receive_forever(process.new_subject())
    })
  list.each([died, timed_out], fn(outcome) {
    assert outcome == local.Unknown
    let result = machine.complete("id", outcome, local.deadline(5000), post)
    assert process.receive(sent, 0) == Error(Nil)
    assert result == Error(exit.Refused)
  })
  assert machine.complete(
      "id",
      local.Known("known", True),
      local.deadline(5000),
      post,
    )
    == Ok(Nil)
  let assert Ok(body) = process.receive(sent, 0)
  assert string.contains(body, "\"result\":\"known\"")
}

/// After Stop the hub wants no answer any more. Only 401 is about the credential.
pub fn a_stale_delivery_is_no_refused_credential_test() -> Nil {
  let complete = fn(status) {
    let known = local.Known("known", True)
    machine.complete("id", known, local.deadline(0), fn(_) {
      Ok(#(status, [], <<>>))
    })
  }
  assert complete(409) == Ok(Nil)
  assert complete(401) == Error(exit.NotSignedIn)
  assert complete(503) == Error(exit.Refused)
  let closed =
    machine.complete(
      "id",
      local.Known("known", False),
      local.deadline(5000),
      fn(_) { Ok(#(409, [], <<>>)) },
    )
  assert closed == Error(exit.Refused)
}

/// The hub keeps one answer, so a second report of it changes nothing.
pub fn a_result_outlives_a_restart_of_the_hub_test() -> Nil {
  let replies = process.new_subject()
  let report = fn(answers, until) {
    list.each(answers, process.send(replies, _))
    machine.complete("id", local.Known("known", True), until, fn(body) {
      assert string.contains(body, "\"result\":\"known\"")
      let assert Ok(reply) = process.receive(replies, 0)
      reply
    })
  }
  let status = fn(code) { Ok(#(code, [], <<>>)) }
  let lost = Error(ffi.HttpTimeout)
  assert report([lost, status(502), status(204)], local.deadline(20_000))
    == Ok(Nil)
  // The first report arrived, its reply did not.
  assert report([lost, status(409)], local.deadline(20_000)) == Ok(Nil)
  // Only the hub can refuse for good. After the delivery nobody waits.
  assert report([status(503), status(401)], local.deadline(20_000))
    == Error(exit.NotSignedIn)
  assert report([status(422)], local.deadline(20_000)) == Error(exit.Refused)
  assert report([lost], local.deadline(0)) == Error(exit.NoAnswer)
  assert process.receive(replies, 0) == Error(Nil)
}

// Run the same reader as `machine` in a real controlling terminal. Standard
// input is /dev/null, as it would be at EOF after reading the credential.
pub fn in_terminal() -> Nil {
  let assert Ok(terminal) = machine.open_terminal()
  let command = "printf ran"
  let attempt = fn() {
    let deadline = local.deadline(10_000)
    local.respond(command, deadline, machine.ask(terminal, _, deadline))
  }
  let refused = local.Known("Refused locally.", True)
  assert attempt() == refused
  assert attempt() == refused
  assert attempt() == refused
  assert attempt() == local.Known("Exit status: 0\nran", True)
  assert attempt() == refused
}

pub fn canonical_typeahead_and_old_codes_do_not_approve_a_command_test() -> Nil {
  use root <- workspace_test.project
  let input = root <> "/input"
  let assert Ok(#(0, _)) =
    ffi.run_executable("/usr/bin/mkfifo", [input], Nil, fn(_, _) { Nil })
  // Prime canonical input without Enter before starting the VM under script.
  let args = [
    "-c",
    "exec 3<>\"$1\"; printf yes >&3; exec script -qef -E always -c \"$2\" /dev/null <&3",
    "pty",
    input,
    "exec erl +S 1:1 -pa build/dev/erlang/*/ebin -noshell -eval 'cli@machine_test:in_terminal(), halt().' </dev/null",
  ]
  let outcome =
    ffi.run_executable("/bin/sh", args, #(<<>>, []), fn(state, chunk) {
      drive(input, state, chunk)
    })
  let assert Ok(#(0, #(_, codes))) = outcome
  assert list.length(list.unique(codes)) == 5
}

// Keep partial writes until there is a whole prompt. The PTY echoes input.
fn drive(
  input: String,
  state: #(BitArray, List(String)),
  chunk: BitArray,
) -> #(BitArray, List(String)) {
  let #(prefix, codes) = state
  let bytes = <<prefix:bits, chunk:bits>>
  let assert Ok(text) = bit_array.to_string(bytes)
  case
    string.ends_with(text, " to continue: "),
    string.ends_with(text, "Type yes to run: ")
  {
    True, _ -> {
      let code = challenge(text)
      let reply = case codes {
        [] -> {
          assert string.starts_with(text, "yes")
          "\n"
        }
        [old] -> old <> "\n"
        [_, _] -> code <> "!\n"
        [_, _, _] -> code <> "\n"
        _ -> "\n"
      }
      let assert Ok(Nil) = fs.write(input, reply)
      #(<<>>, [code, ..codes])
    }
    _, True -> {
      assert list.length(codes) == 4
      // Two more yes lines queued for the next command, one without Enter.
      let assert Ok(Nil) = fs.write(input, "yes\nyes\nyes")
      #(<<>>, codes)
    }
    _, _ -> #(bytes, codes)
  }
}

pub fn binary_and_long_output_still_return_the_exit_status_and_fit_test() -> Nil {
  let command =
    "printf '\\000\\377'; awk 'BEGIN { for(i=0;i<9000;i++) printf \"é\" }'; exit 3"
  let assert local.Known(text, True) =
    local.respond(command, local.deadline(5000), yes)
  assert string.starts_with(text, "Exit status: 3\n\\x00\\xFFé")
  assert string.ends_with(text, "é\n[output truncated]")
  assert string.code_unit_size(text) <= 16_000
}
