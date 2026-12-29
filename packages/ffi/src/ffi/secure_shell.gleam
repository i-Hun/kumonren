//// One command on another host over SSH, through the client of OTP. The host
//// has to show the ed25519 key of a known fingerprint: the client of OTP does
//// not read `known_hosts` as OpenSSH does. No password is asked.

import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process
import gleam/list
import gleam/result
import gleam/string

/// Where to sign in. The directory holds `id_ed25519`, and `host_key` is the
/// fingerprint of the host, as `ssh-keygen -lf` prints it: `SHA256:…`.
type Login {
  Login(
    host: String,
    port: Int,
    user: String,
    directory: String,
    host_key: String,
  )
}

/// The exit status and what the command wrote to standard output and errors.
type Printed =
  #(Int, BitArray, BitArray)

/// Why nothing is printed. The command may have run.
type Failure {
  Failure(detail: String)
}

type Connection

type Event {
  Data(stream: Int, bytes: BitArray)
  Status(Int)
  Signalled
  Closed
  Other
  TooLate
}

/// Time to close and to answer after the limit of a command.
const spare_ms = 5000

@external(erlang, "application", "ensure_all_started")
fn start_application(name: Atom) -> Dynamic

@external(erlang, "unicode", "characters_to_list")
fn charlist(text: String) -> Dynamic

@external(erlang, "unicode", "characters_to_binary")
fn text(characters: Dynamic) -> String

@external(erlang, "gleam_stdlib", "identity")
fn callback(accept: fn(Dynamic, Dynamic) -> Bool) -> Dynamic

@external(erlang, "ssh", "connect")
fn connect(
  host: Dynamic,
  port: Int,
  options: List(#(Atom, Dynamic)),
  timeout: Int,
) -> Result(Connection, Dynamic)

@external(erlang, "ssh", "close")
fn close(connection: Connection) -> Dynamic

@external(erlang, "ssh_connection", "session_channel")
fn open_channel(connection: Connection, timeout: Int) -> Result(Int, Dynamic)

@external(erlang, "ssh_connection", "exec")
fn exec(
  connection: Connection,
  channel: Int,
  command: Dynamic,
  timeout: Int,
) -> Dynamic

@external(erlang, "ssh_connection", "send")
fn send(
  connection: Connection,
  channel: Int,
  data: BitArray,
  timeout: Int,
) -> Dynamic

@external(erlang, "ssh_connection", "send_eof")
fn send_eof(connection: Connection, channel: Int) -> Dynamic

@external(erlang, "ssh_connection", "adjust_window")
fn adjust_window(connection: Connection, channel: Int, bytes: Int) -> Dynamic

/// Runs a command line on the host with `input` on its standard input, each on
/// a connection of its own. More than `limit_bytes` of output, or more than the
/// milliseconds of the call, gives up. `failed` makes the error of the caller.
pub fn transport(
  host: String,
  port: Int,
  user: String,
  directory: String,
  host_key: String,
  limit_bytes: Int,
  failed failed: fn(String) -> error,
) -> fn(String, BitArray, Int) -> Result(#(Int, BitArray, BitArray), error) {
  let login = Login(host:, port:, user:, directory:, host_key:)
  fn(command, input, limit_ms) {
    run(login, command, input, limit_ms, limit_bytes)
    |> result.map_error(fn(failure) { failed(failure.detail) })
  }
}

fn run(
  login: Login,
  command: String,
  input: BitArray,
  limit_ms: Int,
  limit_bytes: Int,
) -> Result(Printed, Failure) {
  let reply = process.new_subject()
  // A process of its own, so no late message of the connection stays behind.
  let worker =
    process.spawn_unlinked(fn() {
      process.send(reply, session(login, command, input, limit_ms, limit_bytes))
    })
  let monitor = process.monitor(worker)
  let found =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(_) {
      Error(Failure("the connection broke"))
    })
    |> process.selector_receive(limit_ms * 2 + spare_ms)
  process.demonitor_process(monitor)
  case found {
    Ok(printed) -> printed
    Error(Nil) -> {
      process.kill(worker)
      Error(Failure("no answer in time"))
    }
  }
}

fn session(
  login: Login,
  command: String,
  input: BitArray,
  limit_ms: Int,
  limit_bytes: Int,
) -> Result(Printed, Failure) {
  let _ = start_application(atom.create("ssh"))
  let option = fn(name, value) { #(atom.create(name), value) }
  let options = [
    option("user", charlist(login.user)),
    option("user_dir", charlist(login.directory)),
    option("auth_methods", charlist("publickey")),
    option(
      "silently_accept_hosts",
      dynamic.array([
        atom.to_dynamic(atom.create("sha256")),
        callback(fn(_, shown) { text(shown) == login.host_key }),
      ]),
    ),
    option("user_interaction", dynamic.bool(False)),
    option("save_accepted_host", dynamic.bool(False)),
    option("connect_timeout", dynamic.int(limit_ms)),
    // A connection whose process was killed would else stay open.
    option("idle_time", dynamic.int(spare_ms)),
    // The fingerprint is of the ed25519 key, so no other one is asked for.
    option(
      "preferred_algorithms",
      dynamic.list([
        dynamic.array([
          atom.to_dynamic(atom.create("public_key")),
          dynamic.list([atom.to_dynamic(atom.create("ssh-ed25519"))]),
        ]),
      ]),
    ),
  ]
  use connection <- result.try(
    connect(charlist(login.host), login.port, options, limit_ms)
    |> result.map_error(not_connected),
  )
  let printed = talk(connection, command, input, limit_ms, limit_bytes)
  let _ = close(connection)
  printed
}

/// Erlang says why as an atom or as a list of characters.
fn not_connected(reason: Dynamic) -> Failure {
  Failure(case decode.run(reason, decode.list(decode.int)) {
    Ok(codes) ->
      codes
      |> list.filter_map(string.utf_codepoint)
      |> string.from_utf_codepoints
    Error(_) -> string.inspect(reason)
  })
}

fn talk(
  connection: Connection,
  command: String,
  input: BitArray,
  limit_ms: Int,
  limit_bytes: Int,
) -> Result(Printed, Failure) {
  use channel <- result.try(
    open_channel(connection, limit_ms)
    |> result.map_error(not_connected),
  )
  let lost = fn(step) { Failure("SSH did not " <> step) }
  use _ <- result.try(expect(
    exec(connection, channel, charlist(command), limit_ms),
    "success",
    lost("run the command"),
  ))
  use _ <- result.try(case input {
    <<>> -> Ok(Nil)
    _ ->
      expect(
        send(connection, channel, input, limit_ms),
        "ok",
        lost("take the input"),
      )
  })
  // A command that has ended already no longer takes the end of its input.
  let _ = send_eof(connection, channel)
  let late = process.new_subject()
  let timer = process.send_after(late, limit_ms, TooLate)
  let events =
    process.new_selector()
    |> process.select(late)
    |> process.select_record(atom.create("ssh_cm"), 2, event)
  let printed =
    collect(events, connection, channel, #(-1, <<>>, <<>>), limit_bytes)
  process.cancel_timer(timer)
  printed
}

fn expect(
  answer: Dynamic,
  wanted: String,
  otherwise: Failure,
) -> Result(Nil, Failure) {
  case answer == atom.to_dynamic(atom.create(wanted)) {
    True -> Ok(Nil)
    False -> Error(otherwise)
  }
}

/// Reads `{ssh_cm, Connection, Message}`.
fn event(message: Dynamic) -> Event {
  let named = fn(name) { atom.to_dynamic(atom.create(name)) }
  let data = named("data")
  let exit_status = named("exit_status")
  let exit_signal = named("exit_signal")
  let closed = named("closed")
  let decoder = {
    use tag <- decode.subfield([2, 0], decode.dynamic)
    case tag {
      _ if tag == data -> {
        use stream <- decode.subfield([2, 2], decode.int)
        use bytes <- decode.subfield([2, 3], decode.bit_array)
        decode.success(Data(stream, bytes))
      }
      _ if tag == exit_status -> {
        use status <- decode.subfield([2, 2], decode.int)
        decode.success(Status(status))
      }
      _ if tag == exit_signal -> decode.success(Signalled)
      _ if tag == closed -> decode.success(Closed)
      _ -> decode.success(Other)
    }
  }
  decode.run(message, decoder) |> result.unwrap(Other)
}

fn collect(
  events: process.Selector(Event),
  connection: Connection,
  channel: Int,
  printed: Printed,
  limit_bytes: Int,
) -> Result(Printed, Failure) {
  let next = fn(printed) {
    collect(events, connection, channel, printed, limit_bytes)
  }
  case process.selector_receive_forever(events) {
    Data(stream:, bytes:) -> {
      let _ = adjust_window(connection, channel, bit_array.byte_size(bytes))
      let #(status, output, errors) = printed
      let printed = case stream {
        0 -> #(status, bit_array.append(output, bytes), errors)
        _ -> #(status, output, bit_array.append(errors, bytes))
      }
      let size = bit_array.byte_size(printed.1) + bit_array.byte_size(printed.2)
      case size > limit_bytes {
        True -> Error(Failure("the command printed too much"))
        False -> next(printed)
      }
    }
    Status(status) -> next(#(status, printed.1, printed.2))
    Signalled -> next(#(-1, printed.1, printed.2))
    Closed -> Ok(printed)
    TooLate -> Error(Failure("the command took too long"))
    Other -> next(printed)
  }
}
