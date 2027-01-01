//// Video generation against a fake server: one paid request, a bounded wait and
//// a bounded file, and no address of an answer.

import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import model_media
import models/media_support.{type Step, Refunded, Reserved, Sent, Settled}

const price = 900_000

const mp4 = <<0, 0, 0, 24, "ftypisom":utf8, "frames":utf8>>

const queued = "{\"id\":\"video_1\",\"status\":\"queued\"}"

const working = "{\"id\":\"video_1\",\"status\":\"in_progress\"}"

const completed =
  "{\"id\":\"video_1\",\"status\":\"completed\",\"url\":\"http://127.0.0.1:1/other.mp4\"}"

fn film(
  url: String,
  steps: Subject(Step),
  timeout_ms: Int,
) -> Result(model_media.Drawing, model_media.Refusal) {
  let assert Ok(filmer) =
    model_media.openai_filmer(
      url:,
      key: "video-key",
      model: "director",
      price_version: "test-1",
      video_price: price,
      timeout_ms:,
      poll_ms: 20,
    )
  model_media.draw(
    media_support.meter(steps, Ok(Nil), Ok(Nil)),
    filmer,
    request_id: "video-1",
    turn_id: "turn-1",
    account: "local",
    period: "all",
    prompt: "a \"fox\" runs",
    turn_limit_micro: 1_000_000,
    turn_request_limit: 10,
  )
}

pub fn a_video_is_awaited_and_taken_from_the_same_server_test() -> Nil {
  let got = process.new_subject()
  let steps = process.new_subject()
  // A look that fails for a moment is repeated.
  let url =
    media_support.server(
      [
        media_support.answered(200, queued),
        media_support.answered(200, working),
        media_support.answered(503, ""),
        media_support.answered(200, completed),
        #(200, [], mp4),
      ],
      got,
    )
  assert film(url, steps, 5000) == Ok(model_media.Drawing(mp4, "mp4", None))
  assert media_support.made(steps)
    == [Reserved(price, 1_000_000), Sent, Settled(price)]
  let assert Ok(#("POST /v1/videos", body)) = process.receive(got, within: 0)
  assert body == "{\"model\":\"director\",\"prompt\":\"a \\\"fox\\\" runs\"}"
  assert media_support.paths(got)
    == [
      "GET /v1/videos/video_1",
      "GET /v1/videos/video_1",
      "GET /v1/videos/video_1",
      "GET /v1/videos/video_1/content",
    ]
}

fn fails(answers: List(media_support.Answered)) -> #(String, List(String)) {
  let got = process.new_subject()
  let steps = process.new_subject()
  let assert Error(model_media.NoAnswer(code)) =
    film(media_support.server(answers, got), steps, 400)
  // What may have been paid stays held.
  assert media_support.made(steps) == [Reserved(price, 1_000_000), Sent]
  #(code, media_support.paths(got))
}

pub fn the_paid_request_is_never_repeated_test() -> Nil {
  list.each([500, 503, 429], fn(status) {
    let #(_, asked) = fails([media_support.answered(status, "{}")])
    assert asked == ["POST /v1/videos"]
  })
}

/// Only the request that starts the video can be refused for free. Once the
/// server works on it, `fails` finds the price held after the same statuses.
pub fn a_video_that_was_not_started_costs_nothing_test() -> Nil {
  let lone = "{\"error\":{\"message\":\"busy\"}}"
  use #(status, body) <- list.each([#(401, ""), #(429, lone), #(503, lone)])
  let steps = process.new_subject()
  let code = "http_" <> int.to_string(status)
  let server =
    media_support.server(
      [media_support.answered(status, body)],
      process.new_subject(),
    )
  assert film(server, steps, 400) == Error(model_media.NoAnswer(code))
  assert media_support.made(steps)
    == [Reserved(price, 1_000_000), Sent, Refunded(code)]
  let #(after, _) =
    fails([
      media_support.answered(200, queued),
      media_support.answered(200, working),
      media_support.answered(401, body),
    ])
  assert after == "http_401"
}

pub fn a_video_that_never_comes_ends_in_time_test() -> Nil {
  let #(code, asked) =
    fails([
      media_support.answered(200, queued),
      media_support.answered(200, working),
    ])
  assert code == "timeout"
  assert list.count(asked, string.starts_with(_, "POST")) == 1
}

pub fn a_video_that_is_known_a_little_later_is_awaited_test() -> Nil {
  let got = process.new_subject()
  let missing = media_support.answered(404, "")
  let url =
    media_support.server(
      [
        media_support.answered(200, queued),
        missing,
        missing,
        media_support.answered(200, working),
        media_support.answered(200, completed),
        #(200, [], mp4),
      ],
      got,
    )
  assert film(url, process.new_subject(), 5000)
    == Ok(model_media.Drawing(mp4, "mp4", None))
}

pub fn a_video_that_stays_unknown_or_is_gone_ends_early_test() -> Nil {
  let missing = media_support.answered(404, "")
  let #(code, asked) = fails([media_support.answered(200, queued), missing])
  assert code == "http_404"
  // The request that makes it, the first look and six more.
  assert list.length(asked) == 8
  let #(code, asked) =
    fails([
      media_support.answered(200, queued),
      media_support.answered(200, working),
      missing,
    ])
  assert code == "http_404"
  assert list.length(asked) == 3
}

pub fn a_failed_video_ends_at_once_test() -> Nil {
  let failed = "{\"status\":\"failed\",\"error\":{\"message\":\"secret\"}}"
  let #(code, asked) =
    fails([
      media_support.answered(200, queued),
      media_support.answered(200, failed),
    ])
  assert code == "video_failed"
  assert list.length(asked) == 2
}

pub fn a_redirect_to_the_file_is_not_followed_test() -> Nil {
  let away = process.new_subject()
  let other = media_support.server([#(200, [], mp4)], away)
  let #(code, _) =
    fails([
      media_support.answered(200, queued),
      media_support.answered(200, completed),
      #(302, [#("location", other)], <<>>),
    ])
  assert code == "http_302"
  assert media_support.paths(away) == []
}

pub fn an_id_stays_one_part_of_the_path_test() -> Nil {
  let odd = "{\"id\":\"../../admin?x=1\"}"
  let #(_, asked) =
    fails([media_support.answered(200, odd), media_support.answered(404, "")])
  assert list.unique(asked)
    == ["POST /v1/videos", "GET /v1/videos/..%2F..%2Fadmin%3Fx%3D1"]
  list.each(["{\"id\":\"..\"}", "{\"id\":\"\"}", "{}"], fn(answer) {
    let #(code, asked) = fails([media_support.answered(200, answer)])
    assert code == "invalid_reply"
    assert asked == ["POST /v1/videos"]
  })
}

pub fn a_file_that_is_no_small_video_is_not_given_test() -> Nil {
  let before = [
    media_support.answered(200, queued),
    media_support.answered(200, completed),
  ]
  let #(code, _) =
    fails(list.append(before, [media_support.answered(200, "<html>")]))
  assert code == "not_a_video"
  let large = bit_array.concat([mp4, <<0:size(80_000_000)>>])
  let #(code, _) = fails(list.append(before, [#(200, [], large)]))
  assert code == "reply_too_large"
}
