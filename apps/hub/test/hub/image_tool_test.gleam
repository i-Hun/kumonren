//// The tool `generate_image` of a turn: the image arrives as a file of the
//// conversation, its price is counted, and a repeat makes no second one.

import files
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/executor_context
import hub/media
import hub/send_support
import hub/spending
import hub/support.{type Turn}
import hub/team_board/shared
import hub/team_board_support.{World} as board
import identity
import model_media
import models
import pog
import storage
import usage

const png = <<0x89, "PNG\r\n":utf8, 0x1A, "\n":utf8, "pixels":utf8>>

fn drawing(
  context: Context,
  model: String,
  price: Int,
  asked: Subject(String),
) -> Context {
  let assert Ok(drawer) =
    model_media.drawer(
      model:,
      price_version: "test-1",
      image_price: price,
      send: fn(prompt) {
        process.send(asked, prompt)
        Ok(png)
      },
    )
  Context(..context, media: media.Media(..context.media, drawer: Some(drawer)))
}

fn hub(run: fn(Context, pog.Connection) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(context, database)
}

fn start(context: Context) -> #(String, Turn) {
  let session = support.fresh("image")
  #(session, support.claimed(context, session))
}

fn generate(
  context: Context,
  turn: Turn,
  call_id: String,
  arguments: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(call_id)),
    #("tool", json.string("generate_image")),
    #("arguments", json.string(arguments)),
  ])
}

pub fn an_image_arrives_as_a_file_and_is_counted_test() -> Nil {
  use context, database <- hub
  let asked = process.new_subject()
  let model = support.fresh("painter")
  let context = drawing(context, model, 40_000, asked)
  let #(session, turn) = start(context)
  let arguments = "{\"prompt\":\"a fox\"}"
  let answer = send_support.content(generate(context, turn, "c1", arguments))
  let assert Ok([file]) = files.list(database, session_id: session)
  assert file.turn_id == Some(turn.id)
  assert string.starts_with(file.name, "image-")
  assert string.ends_with(file.name, ".png")
  assert string.contains(answer, file.name)
  assert string.contains(answer, file.id)
  let assert Ok(Some(kept)) =
    files.read(database, context.bucket, session_id: session, file_id: file.id)
  assert kept.content == png
  // The same call again, as after a crash, neither sends nor keeps a second.
  assert send_support.content(generate(context, turn, "c1", arguments))
    == answer
  assert files.list(database, session_id: session) == Ok([file])
  assert support.count(asked) == 1
  let assert Ok(report) = spending.report(database)
  let assert [line] =
    string.split(report, "\n")
    |> list.filter(string.starts_with(_, model))
  assert line == model <> "  1  40000  0"
}

pub fn a_refused_image_costs_nothing_and_uses_one_request_test() -> Nil {
  use context, database <- hub
  let assert Ok(drawer) =
    model_media.drawer(
      model: support.fresh("painter"),
      price_version: "test-1",
      image_price: 40_000,
      send: fn(_) {
        Error(models.Interrupted(models.Refused(401, models.NotAsked)))
      },
    )
  let context =
    Context(
      ..context,
      media: media.Media(..context.media, drawer: Some(drawer)),
    )
  let #(_, turn) = start(context)
  let draw = fn() {
    send_support.content(generate(context, turn, "c1", "{\"prompt\":\"a\"}"))
  }
  assert draw()
    == "not done: the server did not take the request (http_401); nothing was charged"
  assert usage.turn_used(database, turn.id, "") == Ok(#(0, 1))
  assert draw()
    == "not done: this call was tried before, cost nothing and brought no "
    <> "image. Make a new call to try again"
}

pub fn over_the_limit_of_the_turn_nothing_is_sent_test() -> Nil {
  use context, database <- hub
  let asked = process.new_subject()
  let price = context.turn_limit_micro + 1
  let context = drawing(context, support.fresh("painter"), price, asked)
  let #(session, turn) = start(context)
  let answer =
    send_support.content(generate(context, turn, "c1", "{\"prompt\":\"a\"}"))
  assert answer
    == "not done: a spend limit or the limit of this turn is reached"
  assert files.list(database, session_id: session) == Ok([])
  assert support.count(asked) == 0
}

pub fn a_lead_image_sets_the_margin_for_executor_images_test() -> Nil {
  use world <- board.with_world
  let asked = process.new_subject()
  let context =
    Context(
      ..drawing(world.context, support.fresh("painter"), 40_000, asked),
      turn_limit_micro: 110_000,
      turn_request_limit: 10,
    )
  let lead = split.lead(World(..world, context:)).turn
  let draw = fn(turn) {
    generate(context, turn, "same", "{\"prompt\":\"a fox\"}")
    |> send_support.content
  }
  let made = draw(lead)
  assert string.starts_with(made, "made ")
  assert draw(lead) == made
  let assert [first, _] as parts = split.two()
  split.splits(context, lead, parts)
  let #(child, _) = split.take(context, first.title)
  assert draw(child)
    == "not done: a spend limit or the limit of this turn is reached"
  assert support.count(asked) == 1
  assert usage.turn_used(world.database, lead.id, "") == Ok(#(40_000, 1))
}

/// The old hub settled the executor's own reservation, then died before
/// recording a file. The new hub has plenty of room on the lead's budget.
pub fn a_paid_executor_image_without_a_file_survives_upgrade_test() -> Nil {
  use world <- board.with_world
  let asked = process.new_subject()
  let context = drawing(world.context, support.fresh("painter"), 40_000, asked)
  let lead = split.lead(World(..world, context:)).turn
  let part = split.part(support.fresh("artist"), "")
  split.splits(context, lead, [part])
  let #(child, _) = split.take(context, part.title)
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token: child.token,
      turn_id: child.id,
    )
  let assert Some(drawer) = context.media.drawer
  let id = "image-" <> string.slice(shared.digest([child.id, "same"]), 0, 32)
  let assert Ok(model_media.Drawing(unsettled: None, ..)) =
    model_media.draw(
      context.meter(grant, context.route),
      drawer,
      request_id: id,
      turn_id: child.id,
      account: context.account,
      period: context.period,
      prompt: "a fox",
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
    )
  assert support.count(asked) == 1
  assert files.list(world.database, session_id: grant.session_id) == Ok([])
  let reply =
    generate(context, child, "same", "{\"prompt\":\"a fox\"}")
    |> send_support.content
  assert support.count(asked) == 0
  assert string.starts_with(reply, "not done:")
  assert usage.turn_used(world.database, lead.id, "") == Ok(#(0, 0))
  assert usage.turn_used(world.database, child.id, "") == Ok(#(40_000, 1))
  assert files.list(world.database, session_id: grant.session_id) == Ok([])
}

fn shared_limit(money: Int, requests: Int) -> Nil {
  use world <- board.with_world
  let asked = process.new_subject()
  let context =
    Context(
      ..drawing(world.context, support.fresh("painter"), 40_000, asked),
      turn_limit_micro: money,
      turn_request_limit: requests,
    )
  let lead = split.lead(World(..world, context:)).turn
  let assert [first, second] as parts = split.two()
  split.splits(context, lead, parts)
  let #(a, _) = split.take(context, first.title)
  let #(b, _) = split.take(context, second.title)
  let draw = fn(turn) {
    generate(context, turn, "same", "{\"prompt\":\"a fox\"}")
    |> send_support.content
  }
  let made = draw(a)
  assert string.starts_with(made, "made ")
  assert draw(a) == made
  assert draw(b)
    == "not done: a spend limit or the limit of this turn is reached"
  assert draw(a) == made
  assert support.count(asked) == 1
  assert usage.turn_used(world.database, lead.id, "") == Ok(#(40_000, 1))
  assert usage.turn_used(world.database, a.id, "") == Ok(#(0, 0))
  assert usage.largest_own_request(world.database, lead.id) == Ok(0)
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token: a.token,
      turn_id: a.id,
    )
  let assert Ok([file]) =
    files.list(world.database, session_id: grant.session_id)
  assert file.turn_id == Some(a.id)
}

fn uncertain(db: pog.Connection, turn: Turn) -> Bool {
  let assert Ok(view) = executor_context.read(db, turn.id)
  view.uncertain
}

pub fn an_unsettled_image_only_blocks_the_attempt_that_sent_it_test() -> Nil {
  use world <- split.with_board
  let db = world.database
  let assert Ok(drawer) =
    model_media.drawer(
      model: support.fresh("painter"),
      price_version: "test-1",
      image_price: 100,
      send: fn(_) { Ok(<<"broken":utf8>>) },
    )
  let context =
    Context(
      ..world.context,
      media: media.Media(..world.context.media, drawer: Some(drawer)),
    )
  let lead = split.lead(World(..world, context:)).turn
  let draw = fn(turn) {
    let answer = generate(context, turn, "same", "{\"prompt\":\"sky\"}")
    assert string.contains(send_support.content(answer), "not_an_image")
  }
  draw(lead)
  let assert [first, second] as parts = split.two()
  split.splits(context, lead, parts)
  let #(a, _) = split.take(context, first.title)
  let #(b, _) = split.take(context, second.title)
  assert !uncertain(db, a)
  draw(a)
  assert uncertain(db, a)
  assert !uncertain(db, b)
  assert usage.turn_used(db, lead.id, "") == Ok(#(200, 2))
}

/// Older shared sends had no explicit sender. Both workers used the same
/// call id and journaled an error, but only one request left the hub.
pub fn a_legacy_image_receipt_is_matched_by_turn_and_call_test() -> Nil {
  use world <- split.with_board
  let db = world.database
  let lead = split.lead(world).turn
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead, parts)
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  let call = history.ToolCall("same", "generate_image", "{}")
  let record = fn(turn: Turn) {
    let assert Ok(_) =
      storage.transaction(db, fn(_) { history.TryAgain }, fn(tx) {
        use _ <- result.try(history.record_batch(
          tx,
          turn.id,
          "start",
          [
            history.Said(history.ModelReply("", "", [call])),
            history.CallStarted(call.id),
          ],
          None,
        ))
        history.record_batch(
          tx,
          turn.id,
          "end",
          [
            history.Said(history.ToolResult(call.id, "not done", None)),
          ],
          Some(
            "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"same\",\"outcome\":\"errored\"}]}",
          ),
        )
      })
    assert !uncertain(db, turn)
  }
  record(a)
  record(b)
  let meter = usage.postgres(db)
  let send = fn(payer: Turn, owner: Turn, key: String) {
    let id = "image-" <> string.slice(shared.digest([owner.id, key]), 0, 32)
    let assert Ok(usage.Done) =
      usage.reserve(
        meter,
        id,
        payer.id,
        world.context.account,
        world.context.period,
        "painter",
        "digest",
        "test-1",
        100,
        1000,
        10,
        [],
      )
    assert usage.mark_sent(meter, id) == Ok(Nil)
    id
  }
  let local = send(a, a, "old")
  assert uncertain(db, a)
  assert usage.settle(meter, local, "painter", 1, 1, 0, 0, 100)
    == Ok(usage.Done)
  assert !uncertain(db, a)
  let _ = send(lead, a, call.id)
  assert uncertain(db, a)
  assert !uncertain(db, b)
}

pub fn executor_images_leave_the_lead_one_request_test() -> Nil {
  shared_limit(1_000_000, 2)
}

pub fn executor_images_leave_room_for_the_answers_test() -> Nil {
  shared_limit(99_000, 10)
}

pub fn without_an_image_server_there_is_no_tool_test() -> Nil {
  use context, _db <- hub
  let #(_, turn) = start(context)
  let #(status, _) = generate(context, turn, "c1", "{\"prompt\":\"a fox\"}")
  assert status == 403
}
