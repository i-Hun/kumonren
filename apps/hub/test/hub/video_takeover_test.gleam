//// A video that takes longer than the claim that asked for it: it is paid once
//// and kept, whichever engine has the turn when it is ready.

import files
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/context.{type Context, Context}
import hub/send_support
import hub/support.{type Turn, Turn}
import hub/turn_progress_test
import hub/video_setting
import hub/video_support
import models
import pog
import sessions
import usage

type Answer =
  #(Int, String)

type Slow {
  Slow(
    context: Context,
    database: pog.Connection,
    session: String,
    turn: Turn,
    /// Who waits for the server, one for each request that was paid.
    asked: Subject(Subject(Result(BitArray, models.Interrupted))),
  )
}

/// A turn whose limit has room for one video.
fn slow(run: fn(Slow) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let asked = process.new_subject()
  let context =
    Context(
      ..video_support.with_slow_filmer(context, asked),
      turn_limit_micro: video_support.film_price,
    )
  let session = support.fresh("video")
  let turn = support.claimed(context, session)
  run(Slow(context:, database:, session:, turn:, asked:))
}

/// The request of an engine, which nobody may be there to read.
fn film(slow: Slow, turn: Turn) -> Subject(Answer) {
  let answers = process.new_subject()
  process.spawn(fn() {
    support.call(slow.context, turn, turn.token, "send", "send", [
      #("call_id", json.string("c1")),
      #("tool", json.string("generate_video")),
      #("arguments", json.string("{\"prompt\":\"a fox\"}")),
    ])
    |> process.send(answers, _)
  })
  answers
}

/// The lease ends and another engine claims the turn, as after an expired token.
fn taken_over(slow: Slow) -> Turn {
  let assert Ok(_) =
    pog.query(
      "update sessions.turn set lease_expires_at = clock_timestamp()"
      <> " where turn_id = $1",
    )
    |> pog.parameter(pog.text(slow.turn.id))
    |> pog.execute(slow.database)
  let #(claim_key, body) =
    support.claim_until(slow.context, "Compare " <> slow.session, 1000)
  assert support.text_of(body, "turn_id") == slow.turn.id
  Turn(slow.turn.id, support.text_of(body, "token"), claim_key)
}

pub fn a_video_outlives_the_claim_that_paid_for_it_test() -> Nil {
  use slow <- slow
  let first = film(slow, slow.turn)
  let assert Ok(go) = process.receive(slow.asked, within: 5000)
  let next = taken_over(slow)
  // The first claim is lost for everything else, a new video too.
  assert support.call(
      slow.context,
      slow.turn,
      slow.turn.token,
      "renew",
      "renew",
      [],
    ).0
    == 409
  let assert Ok(#(409, _)) =
    process.receive(film(slow, slow.turn), within: 5000)

  // The same call again waits, instead of asking for a second payment.
  let second = film(slow, next)
  assert process.receive(second, within: 1500) == Error(Nil)
  process.send(go, Ok(video_support.mp4))
  let assert Ok(answer) = process.receive(second, within: 5000)
  let assert Ok([file]) = files.list(slow.database, session_id: slow.session)
  assert string.starts_with(
    send_support.content(answer),
    "made " <> file.name <> ",",
  )
  let assert Ok(#(200, _)) = process.receive(first, within: 5000)
  assert process.receive(slow.asked, within: 0) == Error(Nil)
  assert usage.turn_used(slow.database, slow.turn.id, "")
    == Ok(#(video_support.film_price, 1))
}

pub fn a_video_that_was_refused_is_not_waited_for_test() -> Nil {
  use slow <- slow
  let _first = film(slow, slow.turn)
  let assert Ok(go) = process.receive(slow.asked, within: 5000)
  let second = film(slow, taken_over(slow))
  assert process.receive(second, within: 500) == Error(Nil)
  let refusal = models.Refused(429, models.NotAsked)
  process.send(go, Error(models.Interrupted(refusal)))
  let assert Ok(answer) = process.receive(second, within: 5000)
  assert string.contains(send_support.content(answer), "cost nothing")
}

pub fn a_stopped_turn_neither_waits_for_a_video_nor_keeps_it_test() -> Nil {
  use slow <- slow
  let first = film(slow, slow.turn)
  let assert Ok(go) = process.receive(slow.asked, within: 5000)
  let second = film(slow, slow.turn)
  assert process.receive(second, within: 500) == Error(Nil)
  let assert Ok(_) =
    sessions.stop_turn(
      slow.context.turns,
      session_id: slow.session,
      turn_id: slow.turn.id,
    )
  process.send(go, Ok(video_support.mp4))
  list.each([first, second], fn(answers) {
    let assert Ok(#(409, body)) = process.receive(answers, within: 5000)
    assert string.contains(body, "turn_stopped")
  })
  assert files.list(slow.database, session_id: slow.session) == Ok([])
}

/// Or the hub would call the turn stuck, and pause it, while a video is kept.
pub fn a_repeated_call_has_time_to_wait_for_the_file_test() -> Nil {
  use slow <- slow
  let events = turn_progress_test.start("generate_video", "{}")
  turn_progress_test.write(slow.context, slow.turn, "run", events)
  let assert Ok(pog.Returned(rows: [left], ..)) =
    pog.query(
      "select extract(epoch from local_until - clock_timestamp())::int"
      <> " from sessions.turn where turn_id = $1",
    )
    |> pog.parameter(pog.text(slow.turn.id))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(slow.database)
  assert left > { video_setting.kept_ms / 1000 } - 20
}
