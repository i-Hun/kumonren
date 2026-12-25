//// The tools `get_file` and `send_file` in a turn of the personal agent: what
//// goes to the hub, what reaches the sandbox and what the model reads.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, Turn}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/string

/// No text, so that nothing on the way takes it for one.
const content = <<"a,b\n":utf8, 0, 255>>

const id = "0123456789abcdef0123456789abcdef"

fn encoded() -> String {
  bit_array.base64_encode(content, True)
}

/// A sandbox where every file has the content, and that takes what it gets.
fn answer(command: String) -> fake_sandbox.Answer {
  let digest =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  let measures = string.contains(command, "wc -c")
  case measures, string.contains(command, encoded()) {
    True, False ->
      fake_sandbox.printed(
        int.to_string(bit_array.byte_size(content)) <> "\n" <> digest <> "  -",
      )
    False, False -> fake_sandbox.printed(encoded())
    _, True -> fake_sandbox.printed("")
  }
}

type Run {
  Run(files: List(Call), models: List(Call), commands: List(String))
}

/// A turn whose model makes this one call and then answers.
fn run(
  name: String,
  arguments: List(#(String, String)),
  reply: fake_hub.Reply,
  answer: fn(String) -> fake_sandbox.Answer,
) -> Run {
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> personal_script.asks(name, arguments)
        "model-calls", _ -> personal_script.says("done")
        "files", _ -> reply
        "renew", _ -> personal_script.renewed
        _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
      }
    })
  let commands = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen: commands, answer: answer)
  let end =
    turn.run_with(
      hub.send,
      fn(_) { fake.launcher },
      personal_script.claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
  let of = fn(action) {
    list.filter(hub.calls(), fn(call) { fake_hub.action(call) == action })
  }
  Run(of("files"), of("model-calls"), personal_script.received(commands))
}

fn field(call: Call, name: String) -> String {
  let assert Ok(value) = json.parse(call.body, decode.at([name], decode.string))
  value
}

/// What the model reads after its call.
fn told(run: Run) -> String {
  let assert [_, second] = run.models
  field(second, "input")
}

fn kept(name: String) -> fake_hub.Reply {
  let body =
    json.object([
      #("name", json.string(name)),
      #("content", json.string(encoded())),
    ])
  Ok(#(200, json.to_string(body)))
}

pub fn an_attached_file_is_copied_and_the_model_gets_its_path_test() -> Nil {
  let run = run("get_file", [#("file", id)], kept("it's a.csv"), answer)
  let assert [asked] = run.files
  assert field(asked, "action") == "read"
  assert field(asked, "file") == id
  assert string.contains(
    told(run),
    "saved as files/0123456789ab/it's a.csv, 6 bytes",
  )
  let written =
    list.filter(run.commands, fn(command) {
      string.contains(command, encoded())
    })
  let assert [command] = written
  // The name is an argument and never a part of the script.
  assert string.contains(command, "'files/0123456789ab/it'\\''s a.csv")
  use call <- list.each(run.models)
  assert !string.contains(call.body, encoded())
}

pub fn without_an_id_the_files_are_listed_test() -> Nil {
  use arguments <- list.each([[], [#("file", "")]])
  let reply = Ok(#(200, "{\"content\":\"one file\"}"))
  let run = run("get_file", arguments, reply, answer)
  let assert [asked] = run.files
  assert field(asked, "action") == "list"
  assert string.contains(told(run), "one file")
  assert run.commands == []
}

pub fn a_file_of_the_sandbox_goes_to_the_hub_whole_test() -> Nil {
  let run = run("send_file", [#("path", "out/a.csv")], kept("a.csv"), answer)
  let assert [sent] = run.files
  assert field(sent, "action") == "send"
  assert field(sent, "name") == "out/a.csv"
  assert field(sent, "content") == encoded()
  assert string.contains(told(run), "the person can download a.csv, 6 bytes")
  use call <- list.each(run.models)
  assert !string.contains(call.body, encoded())
}

pub fn a_refusal_of_the_hub_is_told_to_the_model_test() -> Nil {
  let unknown = Ok(#(404, "{\"error\":\"unknown_file\"}"))
  let get = run("get_file", [#("file", id)], unknown, answer)
  assert string.contains(told(get), "error: unknown_file")
  assert get.commands == []
  let full = Ok(#(409, "{\"error\":\"no_room_for_files\"}"))
  let send = run("send_file", [#("path", "a.csv")], full, answer)
  assert string.contains(told(send), "error: no_room_for_files")
}

/// The hub gets the attached bytes again, now as an image for the model.
pub fn an_attached_image_reaches_the_model_test() -> Nil {
  let name = string.repeat("a", 64)
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" ->
          personal_script.asks("get_file", [#("file", id)])
        "model-calls", "model-2" ->
          personal_script.asks("view_image", [
            #("path", "files/0123456789ab/a.png"),
          ])
        "model-calls", _ -> personal_script.says("done")
        "files", _ -> kept("a.png")
        "images", _ ->
          Ok(#(
            200,
            "{\"media_type\":\"image/png\",\"sha256\":\"" <> name <> "\"}",
          ))
        "renew", _ -> personal_script.renewed
        _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
      }
    })
  let commands = process.new_subject()
  let fake = fake_sandbox.start(in: launcher.Running, seen: commands, answer:)
  let end =
    turn.run_with(
      hub.send,
      fn(_) { fake.launcher },
      Turn(..personal_script.claimed, vision: hub_client.SeesImages),
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
  let of = fn(action) {
    list.filter(hub.calls(), fn(call) { fake_hub.action(call) == action })
  }
  let assert [image] = of("images")
  assert field(image, "content") == encoded()
  let assert [_, _, third] = of("model-calls")
  assert string.contains(field(third, "input"), "\"image\":\"" <> name)
}

/// The turn counts a command without an answer as one that may still run, and
/// it knows it by this text.
pub fn a_lost_answer_of_the_sandbox_stays_unknown_test() -> Nil {
  let lost = fn(_) { fake_sandbox.Now(Error(agent_loop.sandbox_unavailable)) }
  use #(name, argument) <- list.each([
    #("get_file", #("file", id)),
    #("send_file", #("path", "a.csv")),
  ])
  let run = run(name, [argument], kept("a.csv"), lost)
  assert string.contains(told(run), "the call may have run")
  assert list.length(run.commands) == 1
}
