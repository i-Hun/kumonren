import exception
import gleam/bit_array
import gleam/bytes_tree
import gleam/crypto
import gleam/erlang/process
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/context.{type Context}
import hub/question_support
import hub/sandbox_reaper
import hub/script_keeper
import hub/send_support
import hub/support.{type Turn}
import hub/turn_progress_test as journal
import mist
import questions
import session_sandboxes
import sessions
import shellout
import simplifile

pub fn stop_after_wait_clears_only_the_old_scripts_on_a_reused_disk_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  let events =
    journal.starting([#("c1", "run_script", "{}"), #("bash", "bash", "{}")])
  journal.write(context, turn, "script", events)
  journal.write(context, turn, "script", events)
  wait(context, turn)
  use home, url <- launcher(name)
  let old = mailbox(home, turn.id, "c1")
  let ordinary = mailbox(home, turn.id, "bash")
  let pass = fn() {
    sandbox_reaper.pass(database, sandbox_reaper.launcher(url, "admin"))
  }
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(old) == Ok(True)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  let successor_session = support.fresh("successor")
  let successor = support.claimed(context, successor_session)
  journal.write(context, successor, "script", journal.start("run_script", "{}"))
  let live = mailbox(home, successor.id, "c1")
  assert pass() == Ok(Nil)
  let cleared = simplifile.is_directory(old)
  assert simplifile.is_directory(live) == Ok(True)
  assert simplifile.is_directory(ordinary) == Ok(True)
  // A later pass must no longer target the successfully cleared identity.
  let _ = mailbox(home, turn.id, "c1")
  end(context, successor_session, successor)
  assert pass() == Ok(Nil)
  assert cleared == Ok(False)
  assert simplifile.is_directory(live) == Ok(False)
  assert simplifile.is_directory(old) == Ok(True)
}

pub fn only_the_sandbox_of_a_waiting_program_is_kept_awake_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  journal.write(context, turn, "script", journal.start("run_script", "{}"))
  let touched = process.new_subject()
  let touches = fn() {
    assert script_keeper.pass(database, fn(sandbox) {
        process.send(touched, sandbox)
        Ok(Nil)
      })
      == Ok(Nil)
    received(touched, []) |> list.filter(fn(sandbox) { sandbox == name })
  }
  // A turn that works touches its sandbox itself.
  assert touches() == []
  wait(context, turn)
  assert touches() == [name]
  assert touches() == [name]
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  assert touches() == []
}

fn received(
  subject: process.Subject(String),
  so_far: List(String),
) -> List(String) {
  case process.receive(subject, 0) {
    Ok(value) -> received(subject, [value, ..so_far])
    Error(Nil) -> so_far
  }
}

pub fn a_long_assistant_call_identity_is_kept_exactly_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  // Distinct digests keep the input from compressing to an indexable size.
  let id =
    int.range(255, 0, [], list.prepend)
    |> list.map(fn(number) { key("call", int.to_string(number)) })
    |> string.concat
  let call = id <> "\u{0000}suffix"
  let events =
    journal.starting([#(call, "run_script", "{}")])
    |> list.take(2)
  journal.write(context, turn, "script", events)
  wait(context, turn)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  use home, url <- launcher(name)
  let parked = mailbox(home, turn.id, call)
  let other = mailbox(home, turn.id, id)
  assert sandbox_reaper.pass(database, sandbox_reaper.launcher(url, "admin"))
    == Ok(Nil)
  assert simplifile.is_directory(parked) == Ok(False)
  assert simplifile.is_directory(other) == Ok(True)
}

pub fn stop_waits_for_the_last_launcher_admission_before_clearing_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  journal.write(context, turn, "script", journal.start("run_script", "{}"))
  let operation = string.lowercase(key(turn.id, "operation"))
  assert session_sandboxes.admit(
      database,
      operation,
      name,
      "command",
      turn.id,
      session,
      1,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  wait(context, turn)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  use home, url <- launcher(name)
  let parked = mailbox(home, turn.id, "c1")
  let pass = fn() {
    sandbox_reaper.pass(database, sandbox_reaper.launcher(url, "admin"))
  }
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(parked) == Ok(True)
  assert session_sandboxes.finish(database, operation)
    == Ok(sessions.operation_changed)
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(parked) == Ok(False)
}

pub fn a_failed_clear_does_not_hold_up_another_and_is_retried_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  journal.write(
    context,
    turn,
    "script",
    journal.starting([
      #("c1", "run_script", "{}"),
      #("c2", "run_script", "{}"),
    ]),
  )
  wait(context, turn)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  use home, url <- launcher(name)
  let blocked = mailbox(home, turn.id, "c1")
  let second = mailbox(home, turn.id, "c2")
  // An invalid live lock prevents confirmation from the real clear command.
  let live = blocked <> "/live"
  let assert Ok(Nil) = simplifile.create_directory_all(live)
  let pass = fn() {
    sandbox_reaper.pass(database, sandbox_reaper.launcher(url, "admin"))
  }
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(blocked) == Ok(True)
  let cleared = simplifile.is_directory(second)
  let _ = mailbox(home, turn.id, "c2")
  let assert Ok(_) = shellout.command("rmdir", [live], in: ".", opt: [])
  process.sleep(2100)
  assert pass() == Ok(Nil)
  assert cleared == Ok(False)
  assert simplifile.is_directory(blocked) == Ok(False)
  assert simplifile.is_directory(second) == Ok(True)
}

pub fn only_a_verified_absence_completes_cleanup_without_a_clear_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("mailbox")
  let context = support.hub(database, None) |> support.in_sandbox(name)
  support.drain(context)
  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  journal.write(context, turn, "script", journal.start("run_script", "{}"))
  wait(context, turn)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  use home, url <- launcher(name)
  let parked = mailbox(home, turn.id, "c1")
  let state_file = home <> "/state"
  let pass = fn() {
    sandbox_reaper.pass(database, sandbox_reaper.launcher(url, "admin"))
  }
  // `/looks` says not running, which is not sufficient: a stopped disk exists.
  let assert Ok(Nil) = simplifile.write(state_file, "stopped")
  assert pass() == Ok(Nil)
  process.sleep(2100)
  let assert Ok(Nil) = simplifile.write(state_file, "running")
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(parked) == Ok(False)

  let session = support.fresh("parked")
  let turn = support.claimed(context, session)
  journal.write(context, turn, "script", journal.start("run_script", "{}"))
  wait(context, turn)
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
  let assert Ok(Nil) = simplifile.write(state_file, "absent")
  assert pass() == Ok(Nil)
  let parked = mailbox(home, turn.id, "c1")
  process.sleep(2100)
  let assert Ok(Nil) = simplifile.write(state_file, "running")
  assert pass() == Ok(Nil)
  assert simplifile.is_directory(parked) == Ok(True)
}

fn wait(context: Context, turn: Turn) -> Nil {
  let assert Ok(_) =
    questions.ask(
      context.database,
      turn_id: turn.id,
      call_id: "c1/1",
      draft: question_support.draft(300),
    )
  assert send_support.wait(context, turn) == #(200, "{\"state\":\"released\"}")
}

fn end(context: Context, session: String, turn: Turn) -> Nil {
  assert sessions.stop_turn(context.turns, session, turn.id)
    == Ok(sessions.StopAsked)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "end", [])
  Nil
}

fn key(turn: String, call: String) -> String {
  crypto.hash(crypto.Sha256, <<turn:utf8, "/", call:utf8>>)
  |> bit_array.base16_encode
  |> string.slice(0, 32)
}

fn mailbox(home: String, turn: String, call: String) -> String {
  let path = home <> "/.kumonren/scripts/" <> key(turn, call)
  let assert Ok(Nil) = simplifile.create_directory_all(path)
  path
}

fn launcher(name: String, run: fn(String, String) -> Nil) -> Nil {
  let assert Ok(output) =
    shellout.command(
      "mktemp",
      ["-d", "./build/reaper.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let home = string.trim(output)
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(serve(_, home, "/v1/sandboxes/" <> name))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let url = "http://127.0.0.1:" <> int.to_string(port)
  use <- exception.defer(fn() {
    process.unlink(server.pid)
    process.send_exit(server.pid)
    let assert Ok(_) = shellout.command("rm", ["-rf", home], in: ".", opt: [])
    Nil
  })
  run(home, url)
}

fn serve(
  incoming: request.Request(mist.Connection),
  home: String,
  root: String,
) -> response.Response(mist.ResponseData) {
  let admin =
    request.get_header(incoming, "authorization") == Ok("Bearer admin")
  let state = case simplifile.read(home <> "/state") {
    Ok(state) -> state
    Error(simplifile.Enoent) -> "running"
    Error(_) -> "unknown"
  }
  let #(status, json) = case admin, incoming.method, incoming.path {
    True, http.Post, path if path == root <> "/looks" && state != "running" -> #(
      409,
      json.object([#("error", json.string("not_running"))]),
    )
    True, http.Post, path if path == root <> "/looks" -> {
      let assert Ok(read) = mist.read_body(incoming, 200_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      let command = support.text_of(body, "command")
      let #(code, output) = case
        shellout.command("bash", ["-c", command], in: home, opt: [])
      {
        Ok(output) -> #(0, output)
        Error(#(code, output)) -> #(code, output)
      }
      #(
        200,
        json.object([
          #("exit_code", json.int(code)),
          #("output", json.string(output)),
          #("timed_out", json.bool(False)),
          #("cut", json.bool(False)),
        ]),
      )
    }
    True, http.Get, path if path == root -> #(
      200,
      json.object([#("state", json.string(state))]),
    )
    _, _, _ -> #(503, json.object([]))
  }
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(json.to_string(json))))
}
