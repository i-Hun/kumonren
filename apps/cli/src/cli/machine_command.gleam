//// One decision, for these bytes only: at the terminal, or by the person's
//// settings in the hub. Neither the command nor its output is
//// ever written to the terminal as control sequences.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process
import gleam/int

pub type Deadline {
  Deadline(wall: Int, monotonic: Int)
}

pub fn deadline(milliseconds: Int) -> Deadline {
  Deadline(ffi.wall_ms() + milliseconds, ffi.monotonic_ms() + milliseconds)
}

// Linux's monotonic clock pauses during suspend. The OS wall clock keeps
// counting, but setting it back must not extend the lease either.
fn remaining(deadline: Deadline) -> Int {
  int.min(
    deadline.monotonic - ffi.monotonic_ms(),
    deadline.wall - ffi.wall_ms(),
  )
}

pub fn over(deadline: Deadline) -> Bool {
  remaining(deadline) <= 0
}

pub type Expired {
  Expired
}

// BEAM receive timeouts also use monotonic time. Recheck on wake, even
// when the message we wanted has already arrived.
pub fn wait(
  selector: process.Selector(a),
  deadline: Deadline,
) -> Result(a, Expired) {
  let left = remaining(deadline)
  use <- bool.guard(left <= 0, Error(Expired))
  case process.selector_receive(selector, int.min(left, 1000)) {
    Error(Nil) -> wait(selector, deadline)
    Ok(value) ->
      case remaining(deadline) > 0 {
        True -> Ok(value)
        False -> Error(Expired)
      }
  }
}

pub type Reply {
  Answer(line: BitArray)
  NoAnswer
}

pub type Outcome {
  Known(text: String, keep_polling: Bool)
  Unknown
}

pub fn respond(
  command: String,
  deadline: Deadline,
  ask: fn(String) -> Reply,
) -> Outcome {
  case bit_array.to_string(display(<<command:utf8>>, <<>>)) {
    Error(Nil) -> Known("Refused locally: cannot display the command.", False)
    Ok(shown) -> {
      // The terminal may hold an unfinished line until Enter. Only a full,
      // fresh code line establishes the boundary for the following yes.
      let code = bit_array.base16_encode(crypto.strong_random_bytes(4))
      let prompt = notice(shown) <> "Type " <> code <> " to continue: "
      let expected = <<code:utf8, 10>>
      let missing = Known("Refused locally: no answer.", False)
      let refused = Known("Refused locally.", True)
      case ask(prompt) {
        Answer(line) if line == expected ->
          case ask("Type yes to run: ") {
            Answer(<<"yes\n":utf8>>) ->
              supervise(deadline, fn() { execute(command) })
            NoAnswer -> missing
            Answer(_) -> refused
          }
        NoAnswer -> missing
        Answer(_) -> refused
      }
    }
  }
}

fn notice(shown: String) -> String {
  "\nLocal /bin/sh -c (UTF-8 bytes, \\xHH escapes):\n\""
  <> shown
  <> "\"\nNot sandboxed. Output goes to the hub and model.\n"
}

/// Without a question: the person's own setting in the hub lets the agent run
/// it. The terminal still shows every command before it starts.
pub fn run(
  command: String,
  deadline: Deadline,
  show: fn(String) -> Result(Nil, error),
) -> Outcome {
  case bit_array.to_string(display(<<command:utf8>>, <<>>)) {
    Error(Nil) -> Known("Refused locally: cannot display the command.", False)
    Ok(shown) ->
      case show(notice(shown) <> "Runs without a question: see Autonomy.\n") {
        Error(_) -> Known("Refused locally: the terminal is closed.", False)
        Ok(Nil) -> supervise(deadline, fn() { execute(command) })
      }
  }
}

fn display(bytes: BitArray, shown: BitArray) -> BitArray {
  case bytes {
    <<n, rest:bytes>> if n >= 32 && n < 127 && n != 34 && n != 92 ->
      display(rest, <<shown:bits, n>>)
    <<n, rest:bytes>> -> {
      let hex = bit_array.base16_encode(<<n>>)
      display(rest, <<shown:bits, "\\x":utf8, hex:utf8>>)
    }
    _ -> shown
  }
}

pub fn supervise(deadline: Deadline, work: fn() -> Outcome) -> Outcome {
  let expired = Known("Refused locally: expired.", False)
  use <- bool.guard(remaining(deadline) <= 0, expired)
  let reply = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      case remaining(deadline) > 0 {
        True -> process.send(reply, work())
        False -> process.send(reply, expired)
      }
    })
  let monitor = process.monitor(pid)
  let outcome =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(_) { Unknown })
    |> wait(deadline)
  process.demonitor_process(monitor)
  case outcome {
    Ok(answer) -> answer
    Error(Expired) -> {
      process.kill(pid)
      Unknown
    }
  }
}

// env starts the shell with a clean environment; a fixed wrapper connects
// stdin to /dev/null. The proposed bytes are a single argv element, never
// interpolated, including when the first byte is '-'.
fn execute(command: String) -> Outcome {
  let args = [
    "-i",
    "PATH=/usr/bin:/bin",
    "/bin/sh",
    "-c",
    "exec /bin/sh -c -- \"$1\" </dev/null",
    "machine",
    command,
  ]
  case ffi.run_executable("/usr/bin/env", args, <<>>, capture) {
    Error(_) -> Known("Refused locally: could not start the command.", False)
    Ok(#(status, bytes)) -> {
      let header = "Exit status: " <> int.to_string(status) <> "\n"
      case bit_array.to_string(text(bytes, <<>>, 15_900)) {
        Ok(output) -> Known(header <> output, True)
        Error(Nil) -> Known(header <> "[unreadable output]", False)
      }
    }
  }
}

// Drain the port until exit, retaining only a bounded prefix and one byte
// to distinguish exact fit. Escape invalid bytes and NUL within that bound.
fn capture(output: BitArray, chunk: BitArray) -> BitArray {
  let room = 15_901 - bit_array.byte_size(output)
  case chunk {
    _ if room == 0 -> output
    <<prefix:bytes-size(room), _:bytes>> -> <<output:bits, prefix:bits>>
    _ -> <<output:bits, chunk:bits>>
  }
}

fn text(bytes: BitArray, out: BitArray, left: Int) -> BitArray {
  case bytes {
    <<>> -> out
    <<0, rest:bytes>> if left >= 4 ->
      text(rest, <<out:bits, "\\x00":utf8>>, left - 4)
    <<0, _:bytes>> -> truncated(out)
    <<c:utf8_codepoint, rest:bytes>> -> {
      let size = bit_array.byte_size(bytes) - bit_array.byte_size(rest)
      case size <= left {
        True -> text(rest, <<out:bits, c:utf8_codepoint>>, left - size)
        False -> truncated(out)
      }
    }
    <<n, rest:bytes>> if left >= 4 -> {
      let hex = bit_array.base16_encode(<<n>>)
      text(rest, <<out:bits, "\\x":utf8, hex:utf8>>, left - 4)
    }
    _ -> truncated(out)
  }
}

fn truncated(out: BitArray) -> BitArray {
  <<out:bits, "\n[output truncated]":utf8>>
}
