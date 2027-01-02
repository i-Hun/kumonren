//// A real command script in place of the sandbox, and a hub over HTTP.

import exception
import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Post}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import identity
import launcher/hosts
import launcher/keyed_get_fixture.{type Event, Admission, Finish, Get, Producer} as fixture
import launcher/router.{type Context, Context}
import sandbox
import shellout
import wisp/simulate

const payload =
  "{\"key\":\"check\",\"host\":\"api.example.com\",\"method\":\"GET\",\"path\":\"/health\"}"

const produce = "printf '%s\\n' '" <> payload <> "'"

const admitted = "{\"hosts\":[\"api.example.com\"]}"

fn context(events: Subject(Event), url: String) -> Context {
  using(events, url, "api.example.com", fn(_, text, seconds) {
    fixture.shell(text, seconds)
  })
}

fn using(
  events: Subject(Event),
  url: String,
  allowed: String,
  run: fn(hosts.Book, String, Int) -> sandbox.Output,
) -> Context {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  let assert Ok(ceiling) = sandbox.hosts(allowed)
  Context(
    counted: fn(work) { work() },
    token: fixture.token,
    hub_url: url,
    gate: None,
    start: fn(_, _) { panic },
    stop: fn(_) { panic },
    remove: fn(_) { panic },
    state: fn(_) { panic },
    run: fn(name, command, seconds, allowance, review) {
      use <- hosts.with(
        book,
        name,
        allowance.hosts,
        busy: sandbox.NotRunning,
        give: fn(_) { Ok(Nil) },
      )
      process.send(events, Producer)
      review(run(book, command, seconds), book, ceiling)
    },
    resume: fn(_, _, _) { panic as "unexpected resume" },
    look: fn(_, _, _) { panic },
    diagnose: fn(_) { panic },
    ready: fn() { panic },
  )
}

fn call(context: Context, key: String, command: String) -> #(Int, String) {
  let response =
    simulate.request(Post, "/v1/sandboxes/a-1/commands")
    |> simulate.header("authorization", "Bearer " <> key)
    |> simulate.header("x-kumonren-turn-id", "turn-a")
    |> simulate.header("x-kumonren-turn-token", fixture.proof)
    |> simulate.json_body(
      json.object([
        #("command", json.string(command)),
        #("timeout_seconds", json.int(3)),
      ]),
    )
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}

fn scoped(context: Context, command: String) -> #(Int, String) {
  call(
    context,
    identity.sandbox_key(secret: fixture.token, name: "a-1"),
    command,
  )
}

fn received(events: Subject(Event)) -> List(Event) {
  case process.receive(events, within: 0) {
    Ok(event) -> [event, ..received(events)]
    Error(_) -> []
  }
}

pub fn returns_only_status_and_calls_with_the_turn_inside_admission_test() -> Nil {
  let events = process.new_subject()
  let ids = process.new_subject()
  let url = fixture.serving(events, admitted, 200, "503", process.send(ids, _))
  let context = context(events, url)
  let command = "kumonren-get printf '\u{0301}diagnostic' >&2\n" <> produce
  assert scoped(context, command)
    == #(
      200,
      "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"503\"}",
    )
  let assert Ok(id) = process.receive(ids, 1000)
  assert received(events)
    == [
      Admission,
      Producer,
      Get(
        dict.from_list([
          #("operation_id", id),
          #("sandbox", "a-1"),
          #("turn_id", "turn-a"),
          #("token", fixture.proof),
          #("key", "check"),
          #("host", "api.example.com"),
          #("method", "GET"),
          #("path", "/health"),
        ]),
      ),
      Finish,
    ]
}

const invalid = #(422, "{\"error\":\"invalid_command\"}")

pub fn only_a_literal_prefix_at_byte_zero_can_request_a_callback_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, fixture.hub(events, admitted, 200, "204"))
  use command <- list.each([
    produce,
    " kumonren-get true 2>/dev/null; " <> produce,
    "kumonren-get\ttrue 2>/dev/null; " <> produce,
  ])
  let assert #(200, body) = scoped(context, command)
  assert json.parse(body, decode.at(["output"], decode.string))
    == Ok(payload <> "\n")
  assert received(events) == [Admission, Producer, Finish]
}

pub fn an_administrator_and_a_retired_turn_cannot_run_a_producer_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, fixture.hub(events, "", 200, "204"))
  let command = "kumonren-get " <> produce
  assert call(context, fixture.token, command) == invalid
  assert received(events) == []
  assert scoped(context, command) == #(401, "{\"error\":\"unauthorized\"}")
  assert received(events) == [Admission]
}

pub fn a_failed_producer_or_stderr_is_not_a_request_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, fixture.hub(events, admitted, 200, "204"))
  use script <- list.each([
    produce <> "; exit 7",
    produce <> " >&2",
    produce <> "; printf '\\000'",
    produce <> "; printf '\\377'",
    "printf '%s' '{'; printf '%s' 'broken'",
  ])
  assert scoped(context, "kumonren-get " <> script) == invalid
  assert received(events) == [Admission, Producer, Finish]
}

fn encoded(text: String) -> String {
  bit_array.base64_encode(<<text:utf8>>, True) <> "."
}

pub fn an_incomplete_run_or_missing_end_marker_cannot_trigger_a_call_test() -> Nil {
  let events = process.new_subject()
  let hub = fixture.hub(events, admitted, 200, "204")
  let valid = encoded(payload)
  use output <- list.each([
    sandbox.Output(valid, 0, sandbox.TimedOut, sandbox.Whole),
    sandbox.Output(valid, 0, sandbox.Exited, sandbox.Cut),
    sandbox.Output(valid, 7, sandbox.Exited, sandbox.Whole),
    sandbox.Output(string.drop_end(valid, 1), 0, sandbox.Exited, sandbox.Whole),
  ])
  let context = using(events, hub, "api.example.com", fn(_, _, _) { output })
  assert scoped(context, "kumonren-get script") == invalid
  assert received(events) == [Admission, Producer, Finish]
}

pub fn no_trailing_request_extra_or_duplicate_field_or_wrong_type_test() -> Nil {
  let events = process.new_subject()
  let url = fixture.hub(events, admitted, 200, "204")
  let prefix = string.drop_end(payload, 1)
  use text <- list.each([
    payload <> payload,
    payload <> " junk",
    "[" <> payload <> "]",
    string.replace(payload, "\"GET\"", "null"),
    string.replace(payload, "\"key\":", "\"other\":"),
    prefix <> ",\"person\":\"who\"}",
    prefix <> ",\"headers\":{}}",
    string.replace(payload, "/health", "\\u002fhealth"),
    prefix <> ",\"ke\\u0079\":\"check\"}",
  ])
  let context =
    using(events, url, "api.example.com", fn(_, _, _) {
      sandbox.Output(encoded(text), 0, sandbox.Exited, sandbox.Whole)
    })
  assert scoped(context, "kumonren-get script") == invalid
  assert received(events) == [Admission, Producer, Finish]
}

pub fn the_limit_is_on_raw_stdout_including_its_last_newline_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, fixture.hub(events, admitted, 200, "200"))
  let padding = int.to_string(4096 - string.code_unit_size(payload) - 1)
  let exact = "kumonren-get printf '%" <> padding <> "s' ''; " <> produce
  assert scoped(context, exact).0 == 200
  let assert [Admission, Producer, Get(_), Finish] = received(events)
  assert scoped(context, exact <> "; printf '\\n'") == invalid
  assert received(events) == [Admission, Producer, Finish]
}

pub fn the_operator_admission_and_other_live_commands_all_have_to_allow_the_host_test() -> Nil {
  let events = process.new_subject()
  use #(ceiling, grant, narrow) <- list.each([
    #("other.example.com", admitted, False),
    #("api.example.com", "{\"hosts\":[]}", False),
    #("api.example.com", admitted, True),
  ])
  let url = fixture.hub(events, grant, 200, "200")
  let context =
    using(events, url, ceiling, fn(book, _, _) {
      case narrow {
        False -> Nil
        True -> {
          let assert Ok(Nil) =
            hosts.start_with(book, "a-1", Some([]), busy: Nil, start: fn(_) {
              Ok(Nil)
            })
          Nil
        }
      }
      sandbox.Output(encoded(payload), 0, sandbox.Exited, sandbox.Whole)
    })
  assert scoped(context, "kumonren-get script") == invalid
  assert received(events) == [Admission, Producer, Finish]
}

pub fn explicit_denial_finishes_without_returning_the_body_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, fixture.hub(events, admitted, 403, "200"))
  assert scoped(context, "kumonren-get " <> produce) == invalid
  let assert [Admission, Producer, Get(_), Finish] = received(events)
  Nil
}

pub fn no_reply_text_headers_or_error_can_be_returned_as_a_status_test() -> Nil {
  let events = process.new_subject()
  use #(status, body) <- list.each([
    #(0, ""),
    #(503, "unavailable"),
    #(500, fixture.synthetic),
    #(200, fixture.synthetic),
    #(200, "200\n"),
    #(200, "2e1"),
    #(200, "999"),
    #(200, "00"),
    #(200, "099"),
    #(200, "103"),
  ])
  let url = fixture.hub(events, admitted, status, body)
  let context =
    using(events, url, "api.example.com", fn(_, _, _) {
      sandbox.Output(encoded(payload), 0, sandbox.Exited, sandbox.Whole)
    })
  let observed = process.new_subject()
  let context =
    Context(..context, state: fn(_) {
      let reply = process.new_subject()
      process.send(observed, reply)
      let assert Ok(state) = process.receive(reply, 2000)
      Ok(state)
    })
  assert scoped(context, "kumonren-get script")
    == #(503, "{\"error\":\"outcome_unknown\"}")
  let assert Ok(reply) = process.receive(observed, 2000)
  let assert [Admission, Producer, Get(_)] = received(events)
  process.send(reply, sandbox.Stopped)
  assert process.receive(events, 2000) == Ok(Finish)
}

/// Capture both streams of a fresh VM, including the real logger. The HTTP
/// peer puts the synthetic key in a header and in rejected response bodies.
pub fn refusal_logs_do_not_contain_credentials_or_request_data_test() -> Nil {
  let assert Ok(log) =
    shellout.command(
      run: "bash",
      with: [
        "-c",
        "exec erl +S 2:2 -noshell -pa build/dev/erlang/*/ebin -s launcher@keyed_get_test no_reply_text_headers_or_error_can_be_returned_as_a_status_test -s init stop",
      ],
      in: ".",
      opt: [],
    )
  assert string.contains(log, "sandbox keyed GET refused")
  use value <- list.each([
    fixture.synthetic,
    fixture.token,
    fixture.proof,
    "api.example.com",
    "/health",
  ])
  let leaked = string.contains(log, value)
  assert !leaked
}

pub fn the_producer_sees_no_credential_in_env_arguments_or_files_test() -> Nil {
  let events = process.new_subject()
  let assert Ok(path) =
    shellout.command(
      run: "mktemp",
      with: ["-d", "build/producer.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(_) =
      shellout.command(run: "rm", with: ["-rf", directory], in: ".", opt: [])
    Nil
  })
  let url = fixture.hub(events, admitted, 200, "204")
  let context =
    using(events, url, "api.example.com", fn(_, command, seconds) {
      fixture.shell_in(directory, command, seconds)
    })
  let command = "kumonren-get set -e
export PROBE=from-'environment'
env -0 > environment
cat /proc/$$/cmdline /proc/$PPID/cmdline > processes
printf '%s%s' from- file > marker
" <> produce
  let response = scoped(context, command)
  let assert Ok(observed) =
    shellout.command(
      run: "find",
      with: [".", "-type", "f", "-exec", "cat", "{}", "+"],
      in: directory,
      opt: [],
    )
  assert response
    == #(
      200,
      "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"204\"}",
    )
  // Do not print the test runner's environment, even on assertion failure.
  let complete =
    string.contains(observed, "PROBE=from-environment")
    && string.contains(observed, "/proc/$$/cmdline")
    && string.contains(observed, "from-file")
  assert complete
  use credential <- list.each([
    fixture.token,
    fixture.proof,
    fixture.synthetic,
    identity.sandbox_key(secret: fixture.token, name: "a-1"),
  ])
  let leaked = string.contains(observed, credential)
  assert !leaked
}

pub fn a_body_goes_to_the_hub_and_filtered_fields_come_back_test() -> Nil {
  let events = process.new_subject()
  let url = fixture.hub(events, admitted, 200, "201\n{\"id\":7}")
  let body = bit_array.base64_encode(<<"{\"q\":1}":utf8>>, True)
  let request =
    string.replace(payload, "\"GET\"", "\"POST\",\"body\":\"" <> body <> "\"")
  let context =
    using(events, url, "api.example.com", fn(_, _, _) {
      sandbox.Output(encoded(request), 0, sandbox.Exited, sandbox.Whole)
    })
  let assert #(200, answer) = scoped(context, "kumonren-get script")
  assert json.parse(answer, decode.at(["output"], decode.string))
    == Ok("201\n{\"id\":7}")
  let assert [Admission, Producer, Get(sent), Finish] = received(events)
  assert dict.get(sent, "body") == Ok(body)
  assert dict.get(sent, "method") == Ok("POST")
}
