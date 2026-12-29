//// Video analysis: what is paid for a question, and its adapter against a fake
//// server.

import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None}
import gleam/string
import model_media
import models
import models/media_support.{type Step, Reserved, Sent, Settled}
import models/ports

const price = 30_000

const webm = <<0x1A, 0x45, 0xDF, 0xA3, "frames":utf8>>

fn watch(
  meter: models.Meter,
  watcher: model_media.Watcher,
  content: BitArray,
  question: String,
) -> Result(model_media.Watched, model_media.Refusal) {
  model_media.watch(
    meter,
    watcher,
    request_id: "analysis-1",
    turn_id: "turn-1",
    account: "local",
    period: "all",
    content:,
    question:,
    turn_limit_micro: 100_000,
    turn_request_limit: 10,
  )
}

fn fake(
  steps: Subject(Step),
  answer: Result(String, models.Interrupted),
) -> model_media.Watcher {
  let assert Ok(watcher) =
    model_media.watcher(
      model: "viewer",
      price_version: "test-1",
      video_price: price,
      send: fn(kind, _, question) {
        process.send(steps, media_support.Described(kind <> " " <> question))
        answer
      },
    )
  watcher
}

pub fn a_question_is_reserved_sent_and_settled_at_its_price_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  assert watch(paying, fake(steps, Ok(" a fox\n")), webm, "who?")
    == Ok(model_media.Watched("a fox", None))
  assert media_support.made(steps)
    == [
      Reserved(price, 100_000),
      Sent,
      media_support.Described("video/webm who?"),
      Settled(price),
    ]
}

pub fn without_money_or_a_second_time_nothing_is_sent_test() -> Nil {
  let steps = process.new_subject()
  let full = media_support.meter(steps, Error(ports.TeamLimitReached), Ok(Nil))
  assert watch(full, fake(steps, Ok("a")), webm, "who?")
    == Error(model_media.LimitReached)
  let again = media_support.meter(steps, Ok(Nil), Error(ports.AlreadyRequested))
  assert watch(again, fake(steps, Ok("a")), webm, "who?")
    == Error(model_media.AlreadyRequested)
  assert media_support.made(steps)
    == [Reserved(price, 100_000), Reserved(price, 100_000), Sent]
}

pub fn what_is_no_video_or_no_question_costs_nothing_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  let large = bit_array.concat([webm, <<0:size(80_000_000)>>])
  list.each(
    [
      #(webm, " "),
      #(webm, string.repeat("a", 4001)),
      #(<<"text":utf8>>, "who?"),
      #(large, "who?"),
    ],
    fn(ask) {
      assert watch(paying, fake(steps, Ok("a")), ask.0, ask.1)
        == Error(model_media.InvalidRequest)
    },
  )
  assert media_support.made(steps) == []
}

fn box(kind: String, body: BitArray) -> BitArray {
  let size = bit_array.byte_size(body) + 8
  bit_array.concat([<<size:32, kind:utf8>>, body])
}

/// An MP4 file of this brand whose tracks have these handlers.
fn mp4(brand: String, tracks: List(String)) -> BitArray {
  let handler = fn(kind) { box("hdlr", <<0:64, kind:utf8, 0:96>>) }
  bit_array.concat([
    box("ftyp", <<brand:utf8, 0:32, "isommp42":utf8>>),
    // The sound or the frames may hold any bytes.
    box("mdat", <<"hdlr":utf8, 0:64, "vide":utf8>>),
    box("moov", bit_array.concat(list.map(tracks, handler))),
  ])
}

/// They begin like an MP4 video.
pub fn a_picture_or_a_recording_is_no_video_and_costs_nothing_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  let ask = watch(paying, fake(steps, Ok("a fox")), _, "who?")
  let brands = [
    "heic", "heix", "hevc", "mif1", "msf1", "avif", "avis", "M4A ", "M4B ",
  ]
  list.each(brands, fn(brand) {
    assert ask(mp4(brand, [])) == Error(model_media.InvalidRequest)
  })
  // A phone calls its recordings plain MP4.
  assert ask(mp4("mp42", ["soun"])) == Error(model_media.InvalidRequest)
  assert ask(mp4("qt  ", ["soun"])) == Error(model_media.InvalidRequest)
  assert media_support.made(steps) == []
  use file <- list.each([
    mp4("mp42", ["soun", "vide"]),
    mp4("M4V ", ["vide"]),
    mp4("qt  ", ["vide", "soun"]),
    // Cut before its tracks, so nobody can tell.
    mp4("isom", []),
  ])
  let assert Ok(_) = ask(file)
}

pub fn an_empty_answer_stays_held_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  assert watch(paying, fake(steps, Ok(" ")), webm, "who?")
    == Error(model_media.NoAnswer("empty_answer"))
  assert !list.contains(media_support.made(steps), Settled(price))
}

fn send_to(url: String) -> Result(model_media.Watched, model_media.Refusal) {
  let assert Ok(watcher) =
    model_media.openai_watcher(
      url:,
      key: "watch-key",
      model: "viewer",
      price_version: "test-1",
      video_price: price,
      timeout_ms: 2000,
    )
  watch(
    media_support.meter(process.new_subject(), Ok(Nil), Ok(Nil)),
    watcher,
    webm,
    "who?",
  )
}

pub fn the_adapter_sends_the_video_as_a_data_url_test() -> Nil {
  let got = process.new_subject()
  let answer = "{\"choices\":[{\"message\":{\"content\":\"a fox\"}}]}"
  let assert Ok(watched) =
    send_to(media_support.server([media_support.answered(200, answer)], got))
  assert watched.answer == "a fox"
  let assert Ok(#("POST /v1/chat/completions", body)) =
    process.receive(got, within: 100)
  assert body
    == "{\"model\":\"viewer\",\"messages\":[{\"role\":\"user\",\"content\":["
    <> "{\"type\":\"text\",\"text\":\"who?\"},"
    <> "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/webm;base64,"
    <> bit_array.base64_encode(webm, True)
    <> "\"}}]}]}"
}

pub fn an_answer_that_cannot_be_read_is_named_test() -> Nil {
  let got = process.new_subject()
  list.each(
    [
      #(media_support.answered(200, "{\"choices\":[]}"), "invalid_reply"),
      #(media_support.answered(500, "{}"), "http_500"),
    ],
    fn(bad) {
      assert send_to(media_support.server([bad.0], got))
        == Error(model_media.NoAnswer(bad.1))
    },
  )
}
