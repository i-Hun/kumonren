//// An image from the engine to the provider: the hub checks and keeps the bytes,
//// the history holds a name, and only the request to the provider has the bytes
//// again. The provider speaks real HTTP on this computer and costs nothing.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/string
import hub/context.{type Context, Context}
import hub/kept_objects
import hub/spent_images
import hub/support.{type Turn}
import images
import mist
import models
import objects
import pog
import sessions

const image_tokens = 24_000

/// Every byte value, so that nothing on the way reads the bytes as text.
fn png(number: Int) -> BitArray {
  let bytes =
    list.repeat(Nil, 256)
    |> list.index_fold(<<>>, fn(bytes, _, index) { <<bytes:bits, index>> })
  <<0x89, "PNG":utf8, 13, 10, 26, 10, number:32, bytes:bits>>
}

/// An OpenAI-compatible server that reports the body of every request.
fn provider(bodies: Subject(String)) -> models.Provider {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 30_000_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      process.send(bodies, body)
      response.new(200)
      |> response.set_body(
        mist.Bytes(bytes_tree.from_string(
          "{\"model\":\""
          <> support.model
          <> "\",\"choices\":[{\"message\":{\"content\":\"a chart\"}}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}}",
        )),
      )
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let assert Ok(provider) =
    models.openai_provider(
      url: "http://127.0.0.1:" <> int.to_string(number),
      key: "provider-key",
      timeout_ms: 20_000,
      effort: "",
      plan: [],
    )
  provider
}

fn seeing(database: pog.Connection, bodies: Subject(String)) -> Context {
  let context = support.hub(database, Some(provider(bodies)))
  let assert Ok(route) = models.seeing(context.route, image_tokens)
  Context(..context, route:)
}

fn upload(context: Context, turn: Turn, content: BitArray) -> #(Int, String) {
  support.call(context, turn, turn.token, "images", "image", [
    #("content", json.string(bit_array.base64_encode(content, True))),
  ])
}

fn shown(context: Context, turn: Turn, content: BitArray) -> String {
  let assert #(200, kept) = upload(context, turn, content)
  support.text_of(kept, "sha256")
}

fn event(kind: String, fields: List(#(String, Json))) -> Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

/// Records a call of the tool with a result that shows this image.
fn record(
  context: Context,
  turn: Turn,
  id: String,
  image: Option(String),
) -> #(Int, String) {
  let made =
    json.object([
      #("id", json.string(id)),
      #("name", json.string("view_image")),
      #("arguments", json.string("{\"path\":\"a.png\"}")),
    ])
  let image = case image {
    Some(name) -> [#("image", json.string(name))]
    None -> []
  }
  let events = [
    event("assistant", [
      #("text", json.string("")),
      #("tool_calls", json.preprocessed_array([made])),
    ]),
    event("started", [#("call_id", json.string(id))]),
    event("tool_result", [
      #("call_id", json.string(id)),
      #("content", json.string("a.png")),
      ..image
    ]),
  ]
  support.call(context, turn, turn.token, "events", "events-" <> id, [
    #("events", json.preprocessed_array(events)),
  ])
}

fn working_copy(context: Context, turn: Turn) -> String {
  let assert #(200, copy) =
    support.call(context, turn, turn.token, "context", "context", [
      #("tools_bytes", json.int(0)),
    ])
  copy
}

fn input(image: String) -> String {
  "{\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"a\",\"content\":\"a.png\",\"image\":\""
  <> image
  <> "\"}]}"
}

fn ask(
  context: Context,
  turn: Turn,
  key: String,
  input: String,
) -> #(Int, String) {
  let body = support.model_body_with(support.model, input)
  support.call(context, turn, turn.token, "model-calls", key, body)
}

fn received(bodies: Subject(String)) -> List(String) {
  case process.receive(bodies, within: 0) {
    Ok(body) -> [body, ..received(bodies)]
    Error(Nil) -> []
  }
}

pub fn an_image_reaches_the_provider_byte_for_byte_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = seeing(database, bodies)
  let turn = support.claimed(context, support.fresh("s"))
  let name = shown(context, turn, png(1))
  let assert #(200, _) = record(context, turn, "a", Some(name))

  // The history and the working copy hold the name and no byte.
  let encoded = bit_array.base64_encode(png(1), True)
  let assert #(200, history) =
    support.call(context, turn, turn.token, "history", "history", [])
  let copy = working_copy(context, turn)
  list.each([history, copy], fn(text) {
    assert string.contains(text, "\"image\":\"" <> name <> "\"")
    assert !string.contains(text, encoded)
  })
  // The status line counts the image: a quarter of the input.
  assert string.contains(copy, "Context: 25% full")

  let assert #(200, answer) = ask(context, turn, "model-2", input(name))
  let assert [sent] = received(bodies)
  assert string.contains(
    sent,
    "{\"role\":\"tool\",\"tool_call_id\":\"a\",\"content\":\"a.png\"},{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Image "
      <> string.slice(name, 0, 12)
      <> "\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,"
      <> encoded
      <> "\"}}]}]",
  )
  // The next engine repeats the request: the saved answer, no second send.
  assert ask(context, turn, "model-2", input(name)) == #(200, answer)
  assert received(bodies) == []
}

pub fn an_image_of_another_turn_is_refused_before_money_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = seeing(database, bodies)
  let turn = support.claimed(context, support.fresh("s"))
  let other = support.claimed(context, support.fresh("s"))
  let name = shown(context, other, png(2))
  use image <- list.each([name, string.repeat("0", 64)])
  assert ask(context, turn, "model-1", input(image))
    == #(409, "{\"error\":\"unknown_image\"}")
  assert received(bodies) == []
  assert context.turn_costs([turn.id]) == Ok([])
}

pub fn only_images_within_the_limits_are_kept_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let turn = support.claimed(context, support.fresh("s"))
  let largest = <<png(0):bits, 0:size({ { images.byte_limit - 268 } * 8 })>>
  assert bit_array.byte_size(largest) == images.byte_limit
  let _ = shown(context, turn, largest)
  assert upload(context, turn, <<largest:bits, 0>>)
    == #(422, "{\"error\":\"image_too_large\"}")
  list.each([<<>>, <<"text":utf8>>, <<"<svg/>":utf8>>], fn(content) {
    assert upload(context, turn, content)
      == #(422, "{\"error\":\"not_an_image\"}")
  })
  assert support.call(context, turn, turn.token, "images", "image", [
      #("content", json.string("not base64!")),
    ])
    == #(422, "{\"error\":\"invalid_body\"}")
  list.repeat(Nil, images.turn_limit - 1)
  |> list.index_map(fn(_, index) { shown(context, turn, png(index + 1)) })
  assert upload(context, turn, png(100))
    == #(409, "{\"error\":\"too_many_images\"}")
  // What the turn has may be shown again.
  let _ = shown(context, turn, png(1))
  Nil
}

/// Without the lock of the turn several of them would see room for one more.
pub fn images_at_the_same_time_keep_the_limit_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let turn = support.claimed(context, support.fresh("s"))
  let statuses = process.new_subject()
  let count = images.turn_limit + 6
  list.repeat(Nil, count)
  |> list.index_map(fn(_, index) {
    process.spawn(fn() {
      let status = {
        use database <- support.with_database
        let context = Context(..context, database:)
        upload(context, turn, png(index)).0
      }
      process.send(statuses, status)
    })
  })
  let got =
    list.repeat(Nil, count)
    |> list.map(fn(_) {
      let assert Ok(status) = process.receive(statuses, within: 20_000)
      status
    })
  assert list.count(got, fn(status) { status == 200 }) == images.turn_limit
  assert list.count(got, fn(status) { status == 409 }) == 6
}

pub fn only_the_owner_of_a_running_turn_adds_images_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let turn = support.claimed(context, support.fresh("s"))
  let other = support.claimed(context, support.fresh("s"))
  assert upload(context, support.Turn(..turn, token: other.token), png(1))
    == #(403, "{\"error\":\"other_turn\"}")
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("test")),
    ])
  assert upload(context, turn, png(1))
    == #(409, "{\"error\":\"turn_finished\"}")
}

pub fn a_model_without_images_takes_none_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = seeing(database, bodies)
  let #(key, claim) = support.open_and_claim(context, support.fresh("s"))
  assert string.contains(claim, "\"sees_images\":true")
  let turn =
    support.Turn(
      support.text_of(claim, "turn_id"),
      support.text_of(claim, "token"),
      key,
    )
  let name = shown(context, turn, png(1))
  let assert #(200, _) = record(context, turn, "a", Some(name))

  // The setting is gone while the turn goes on: the turn continues blind.
  let blind = Context(..context, route: support.hub(database, None).route)
  let assert #(200, claim) = support.claim(blind, key)
  assert string.contains(claim, "\"sees_images\":false")
  let refused = #(409, "{\"error\":\"images_not_allowed\"}")
  assert upload(blind, turn, png(1)) == refused
  assert ask(blind, turn, "model-2", input(name)) == refused
  assert received(bodies) == []
  assert !string.contains(working_copy(blind, turn), "\"image\"")
}

/// A token costs one microdollar. The text alone fits the limit of the turn.
pub fn an_image_over_the_limit_of_the_turn_is_not_sent_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = Context(..seeing(database, bodies), turn_limit_micro: 10_000)
  let turn = support.claimed(context, support.fresh("s"))
  let name = shown(context, turn, png(1))
  assert ask(context, turn, "model-1", input(name))
    == #(409, "{\"error\":\"turn_limit_reached\"}")
  assert received(bodies) == []
  let assert #(200, _) =
    ask(
      context,
      turn,
      "model-2",
      string.replace(input(name), ",\"image\":\"" <> name <> "\"", ""),
    )
  Nil
}

pub fn a_removed_result_takes_its_image_along_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let turn = support.claimed(context, support.fresh("s"))
  let name = shown(context, turn, png(1))
  let assert #(200, _) = record(context, turn, "a", Some(name))
  let assert #(200, _) =
    support.call(context, turn, turn.token, "edit-result", "edit", [
      #("result", json.int(3)),
      #("action", json.string("remove")),
    ])
  let copy = working_copy(context, turn)
  assert !string.contains(copy, name)
  assert string.contains(copy, "tool result 3: removed")
  // The full text of the result stays readable, as for any other.
  let assert #(200, part) =
    support.call(context, turn, turn.token, "read-result", "read", [
      #("result", json.int(3)),
      #("offset", json.int(0)),
    ])
  assert support.text_of(part, "content") == "a.png"
}

pub fn a_name_that_is_no_digest_is_not_recorded_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let turn = support.claimed(context, support.fresh("s"))
  assert record(context, turn, "a", Some("a.png"))
    == #(422, "{\"error\":\"invalid_body\"}")
}

/// Nobody can name them any more. A turn that may still work keeps its own, and
/// a copy of the bucket needs those.
pub fn the_images_of_a_turn_that_is_over_leave_test() -> Nil {
  use database <- support.with_database
  let context = seeing(database, process.new_subject())
  let ended = support.claimed(context, support.fresh("s"))
  let running = support.claimed(context, support.fresh("s"))
  let session = support.fresh("s")
  let stopping = support.claimed(context, session)
  let name = shown(context, ended, png(1))
  let _ = shown(context, running, png(1))
  let _ = shown(context, stopping, png(1))
  let waiting = support.claimed(context, support.fresh("s"))
  let _ = shown(context, waiting, png(1))
  let assert #(200, _) =
    support.call(context, ended, ended.token, "fail", "fail", [
      #("code", json.string("test")),
    ])
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(context.turns, session_id: session, turn_id: stopping.id)
  let until = Some("2100-01-01T00:00:00Z")
  let assert Ok(Nil) = sessions.wait_claim(database, waiting.id, 1, until)
  // What the finished turn sends does not reach the bucket.
  let assert Ok(objects) = context.bucket.list("")
  assert upload(context, ended, png(2))
    == #(409, "{\"error\":\"turn_finished\"}")
  assert context.bucket.list("") == Ok(objects)
  let find = fn(turn: Turn) {
    images.find(database, context.bucket, turn_id: turn.id, sha256: name)
  }
  let copied = fn() {
    let assert Ok(names) = kept_objects.for_copy(database)
    let names = string.split(names, "\n")
    list.count(objects, list.contains(names, _))
  }
  assert copied() == 4
  let assert Ok(removed) = spent_images.remove(database)
  assert removed >= 1
  assert find(ended) == Ok(None)
  let assert Ok(Some(_)) = find(running)
  let assert Ok(Some(_)) = find(stopping)
  let assert Ok(Some(_)) = find(waiting)
  // A backup of the database from before still finds the object.
  assert copied() == 4
}

/// An S3 server that is away for the first two requests and then answers each
/// with this content.
fn waking_bucket(content: BitArray) -> objects.Bucket {
  let port = process.new_subject()
  let assert Ok(calls) =
    actor.new(1)
    |> actor.on_message(fn(count, asker) {
      process.send(asker, count)
      actor.continue(count + 1)
    })
    |> actor.start
  let assert Ok(_) =
    mist.new(fn(_: Request(mist.Connection)) {
      let #(status, body) = case
        actor.call(calls.data, 5000, fn(asker) { asker }) > 2
      {
        True -> #(200, content)
        False -> #(503, <<>>)
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_bit_array(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let assert Ok(settings) =
    objects.settings(
      url: "http://127.0.0.1:" <> int.to_string(number),
      region: "local",
      bucket: "test",
      access_key: "key",
      secret_key: "secret",
    )
  objects.bucket(settings, earlier: None)
}

/// A refusal would end the turn.
pub fn a_model_request_outlives_a_restart_of_the_bucket_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = seeing(database, bodies)
  let turn = support.claimed(context, support.fresh("s"))
  let name = shown(context, turn, png(1))
  let context = Context(..context, bucket: waking_bucket(png(1)))
  let assert #(200, _) = ask(context, turn, "model-1", input(name))
  let assert [_] = received(bodies)
  Nil
}

pub fn a_lost_image_costs_nothing_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let context = seeing(database, bodies)
  let turn = support.claimed(context, support.fresh("s"))
  let name = shown(context, turn, png(1))
  let empty = Context(..context, bucket: objects.in_memory())
  assert ask(empty, turn, "model-1", input(name))
    == #(503, "{\"error\":\"try_again\"}")
  assert received(bodies) == []
  assert context.turn_costs([turn.id]) == Ok([])
}
