//// The tool `view_image` in a turn of the personal agent: who gets it, what goes
//// to the hub and what the next model request says.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, Turn}
import engine/launcher
import engine/model_profile.{type ModelProfile, Free, Guided}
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

const content = <<0x89, "PNG":utf8, 13, 10, 26, 10, 0, 255>>

const name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

fn sandbox(commands: process.Subject(String)) -> fake_sandbox.Fake {
  let digest =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  fake_sandbox.start(in: launcher.Running, seen: commands, answer: fn(command) {
    case string.contains(command, "sha256sum") {
      True ->
        fake_sandbox.printed(
          int.to_string(bit_array.byte_size(content)) <> "\n" <> digest <> "  -",
        )
      False -> fake_sandbox.printed(bit_array.base64_encode(content, True))
    }
  })
}

/// A hub whose model looks at an image and then answers with `second`.
fn hub(
  image: fake_hub.Reply,
  second: fn(Int) -> fake_hub.Reply,
) -> fake_hub.Hub {
  let count = fake_hub.counter()
  use action, call <- fake_hub.start
  case action, call.key {
    "model-calls", "model-1" ->
      personal_script.asks("view_image", [#("path", "a.png")])
    "model-calls", _ -> second(count())
    "images", _ -> image
    "renew", _ -> personal_script.renewed
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

fn kept() -> fake_hub.Reply {
  Ok(#(200, "{\"media_type\":\"image/png\",\"sha256\":\"" <> name <> "\"}"))
}

fn run(
  hub: fake_hub.Hub,
  vision: hub_client.Vision,
  profile: ModelProfile,
) -> #(turn.End, List(String)) {
  let commands = process.new_subject()
  let fake = sandbox(commands)
  let end =
    turn.run_with(
      hub.send,
      fn(_) { fake.launcher },
      Turn(..personal_script.claimed, vision:, profile:),
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  #(end, personal_script.received(commands))
}

fn calls(hub: fake_hub.Hub, action: String) -> List(Call) {
  list.filter(hub.calls(), fn(call) { fake_hub.action(call) == action })
}

fn input(call: Call) -> String {
  let assert Ok(input) =
    json.parse(call.body, decode.at(["input"], decode.string))
  input
}

pub fn an_image_reaches_the_hub_and_its_name_the_model_test() -> Nil {
  use profile <- list.each([Free, Guided])
  let hub = hub(kept(), fn(_) { personal_script.says("a chart") })
  let #(end, commands) = run(hub, hub_client.SeesImages, profile)
  assert end == turn.Answered
  assert list.length(commands) == 2
  let assert [image] = calls(hub, "images")
  assert json.parse(image.body, decode.at(["content"], decode.string))
    == Ok(bit_array.base64_encode(content, True))
  let assert [first, second] = calls(hub, "model-calls")
  assert string.contains(input(first), "\"name\":\"view_image\"")
  assert string.contains(input(first), "view_image shows you an image file")
  assert string.contains(
    input(second),
    "\"content\":\"a.png: image/png, 10 bytes, image aaaaaaaaaaaa\",\"image\":\""
      <> name
      <> "\"}",
  )
  // The bytes are nowhere but in the request that hands them to the hub.
  let encoded = bit_array.base64_encode(content, False)
  use call <- list.each(hub.calls())
  assert fake_hub.action(call) == "images"
    || !string.contains(call.body, encoded)
}

/// The next engine reads the journal and has to ask the same, or the hub takes
/// the repeat for another request.
pub fn the_next_engine_repeats_the_same_request_test() -> Nil {
  let hub =
    hub(kept(), fn(number) {
      case number {
        1 -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
        _ -> personal_script.says("a chart")
      }
    })
  assert run(hub, hub_client.SeesImages, Free).0 == turn.ClaimLost
  assert run(hub, hub_client.SeesImages, Free) == #(turn.Answered, [])
  let assert [_, lost, repeated] = calls(hub, "model-calls")
  assert string.contains(lost.body, name)
  assert lost.key == repeated.key
  assert lost.body == repeated.body
  assert list.length(calls(hub, "images")) == 1
}

pub fn a_model_without_images_gets_no_such_tool_test() -> Nil {
  use profile <- list.each([Free, Guided])
  let hub = hub(kept(), fn(_) { personal_script.says("no") })
  let #(end, commands) = run(hub, hub_client.TextOnly, profile)
  assert end == turn.Answered
  assert commands == []
  assert calls(hub, "images") == []
  let assert [first, second] = calls(hub, "model-calls")
  assert !string.contains(input(first), "view_image")
  assert string.contains(input(second), "unknown tool")
}

pub fn a_refusal_of_the_hub_is_told_to_the_model_test() -> Nil {
  use #(reply, expected) <- list.each([
    #("not_an_image", "a.png is not a PNG, JPEG, WebP or GIF image"),
    #("too_many_images", "a.png cannot be shown: this task has shown as many"),
    #("image_too_large", "a.png is too large"),
    #("images_not_allowed", "a.png cannot be shown: images_not_allowed"),
  ])
  let refused = Ok(#(422, "{\"error\":\"" <> reply <> "\"}"))
  let hub = hub(refused, fn(_) { personal_script.says("no") })
  assert run(hub, hub_client.SeesImages, Free).0 == turn.Answered
  let assert [_, second] = calls(hub, "model-calls")
  assert string.contains(input(second), expected)
  assert !string.contains(input(second), "\"image\":")
}

fn sees_images(field: String) -> Bool {
  let body =
    "{\"turn_id\":\"t\",\"question\":\"q\",\"model\":\"m\",\"tools\":[],\"token\":\"k\",\"reports\":[],\"claim_seconds\":60,\"sandbox\":null,\"model_profile\":\"free\""
    <> field
    <> "}"
  let assert hub_client.Claimed(turn) =
    hub_client.claim(fn(_) { Ok(#(200, body)) }, "token", "key", False)
  turn.vision == hub_client.SeesImages
}

pub fn a_hub_from_before_images_means_none_test() -> Nil {
  assert !sees_images("")
  assert !sees_images(",\"sees_images\":false")
  assert sees_images(",\"sees_images\":true")
}
