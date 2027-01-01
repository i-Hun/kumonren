//// Image generation: what is paid for an image, and its adapter against a fake
//// server that speaks real HTTP on this computer.

import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option
import gleam/string
import model_media
import models
import models/media_support.{type Step, Described, Reserved, Sent, Settled}
import models/ports

const price = 40_000

const png = <<0x89, "PNG\r\n":utf8, 0x1A, "\n":utf8, "pixels":utf8>>

fn draw(
  steps: Subject(Step),
  meter: models.Meter,
  answer: Result(BitArray, models.Interrupted),
  prompt: String,
) -> Result(model_media.Drawing, model_media.Refusal) {
  let assert Ok(drawer) =
    model_media.drawer(
      model: "painter",
      price_version: "test-1",
      image_price: price,
      send: fn(prompt) {
        process.send(steps, Described(prompt))
        answer
      },
    )
  model_media.draw(
    meter,
    drawer,
    request_id: "image-1",
    turn_id: "turn-1",
    account: "local",
    period: "all",
    prompt:,
    turn_limit_micro: 100_000,
    turn_request_limit: 10,
  )
}

pub fn an_image_is_reserved_sent_and_settled_at_its_price_test() -> Nil {
  let steps = process.new_subject()
  let drawn =
    draw(steps, media_support.meter(steps, Ok(Nil), Ok(Nil)), Ok(png), "a fox")
  assert drawn == Ok(model_media.Drawing(png, "png", option.None))
  assert media_support.made(steps)
    == [Reserved(price, 100_000), Sent, Described("a fox"), Settled(price)]
}

pub fn without_money_nothing_is_sent_test() -> Nil {
  let steps = process.new_subject()
  let full =
    media_support.meter(steps, Error(ports.PersonLimitReached), Ok(Nil))
  assert draw(steps, full, Ok(png), "a fox") == Error(model_media.LimitReached)
  assert media_support.made(steps) == [Reserved(price, 100_000)]
}

pub fn a_request_that_was_sent_is_not_sent_again_test() -> Nil {
  let steps = process.new_subject()
  let again = media_support.meter(steps, Ok(Nil), Error(ports.AlreadyRequested))
  assert draw(steps, again, Ok(png), "a fox")
    == Error(model_media.AlreadyRequested)
  assert media_support.made(steps) == [Reserved(price, 100_000), Sent]
}

pub fn what_is_no_image_stays_held_and_is_not_given_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  assert draw(steps, paying, Ok(<<"<html>":utf8>>), "a fox")
    == Error(model_media.NoAnswer("not_an_image"))
  assert media_support.made(steps)
    == [Reserved(price, 100_000), Sent, Described("a fox")]
  let lost = Error(models.Interrupted(models.Lost("timeout")))
  assert draw(steps, paying, lost, "a fox")
    == Error(model_media.NoAnswer("timeout"))
  assert !list.contains(media_support.made(steps), Settled(price))
}

pub fn a_refused_image_costs_nothing_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  let refused = Error(models.Interrupted(models.Refused(401, models.NotAsked)))
  assert draw(steps, paying, refused, "a fox")
    == Error(model_media.Unbilled("http_401"))
  assert media_support.made(steps)
    == [
      Reserved(price, 100_000),
      Sent,
      Described("a fox"),
      media_support.Refunded("http_401"),
    ]
}

pub fn an_empty_or_endless_description_costs_nothing_test() -> Nil {
  let steps = process.new_subject()
  let paying = media_support.meter(steps, Ok(Nil), Ok(Nil))
  list.each([" \n", string.repeat("a", 4001)], fn(prompt) {
    assert draw(steps, paying, Ok(png), prompt)
      == Error(model_media.InvalidRequest)
  })
  assert media_support.made(steps) == []
}

fn send_to(url: String) -> Result(model_media.Drawing, model_media.Refusal) {
  let steps = process.new_subject()
  let assert Ok(drawer) =
    model_media.openai_drawer(
      url:,
      key: "image-key",
      model: "painter",
      price_version: "test-1",
      image_price: price,
      timeout_ms: 2000,
    )
  model_media.draw(
    media_support.meter(steps, Ok(Nil), Ok(Nil)),
    drawer,
    request_id: "image-2",
    turn_id: "turn-1",
    account: "local",
    period: "all",
    prompt: "a \"fox\"",
    turn_limit_micro: 100_000,
    turn_request_limit: 10,
  )
}

pub fn the_adapter_asks_for_one_image_and_reads_it_test() -> Nil {
  let got = process.new_subject()
  let answer =
    "{\"data\":[{\"b64_json\":\""
    <> bit_array.base64_encode(png, True)
    <> "\"}]}"
  let assert Ok(drawing) =
    send_to(media_support.server([media_support.answered(200, answer)], got))
  assert drawing.content == png
  let assert Ok(#("POST /v1/images/generations", body)) =
    process.receive(got, within: 100)
  assert body == "{\"model\":\"painter\",\"prompt\":\"a \\\"fox\\\"\",\"n\":1}"
}

pub fn an_address_of_an_image_is_not_fetched_test() -> Nil {
  let got = process.new_subject()
  let answer = "{\"data\":[{\"url\":\"http://127.0.0.1:1/cat.png\"}]}"
  assert send_to(media_support.server(
      [media_support.answered(200, answer)],
      got,
    ))
    == Error(model_media.NoAnswer("invalid_reply"))
  assert send_to(media_support.server([media_support.answered(400, "{}")], got))
    == Error(model_media.NoAnswer("http_400"))
}
