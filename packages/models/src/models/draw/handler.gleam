//// Slice: make one image or video from a description, paid like a model
//// request at a price per piece.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/result
import gleam/string
import models/domain
import models/flat_price.{type Paid, type Refusal, Unsendable}
import models/ports
import models/video

/// Characters of a description.
pub const prompt_limit = 4000

/// Bytes of an image that is taken.
pub const image_limit = 10_000_000

pub type Made {
  Image
  Video
}

/// A server that makes images or videos, and the price of one.
pub type Drawer {
  Drawer(
    made: Made,
    model: String,
    price_version: String,
    /// Microdollars per image or video.
    price: Int,
    /// Sends one description once and gives the bytes of what was made.
    send: fn(String) -> Result(BitArray, ports.Interrupted),
  )
}

/// The bytes and the usual ending of their name.
pub type Drawn {
  Drawn(content: BitArray, extension: String)
}

pub fn handle(
  meter: ports.Meter,
  drawer: Drawer,
  command: flat_price.Command,
  prompt: String,
) -> Result(Paid(Drawn), Refusal) {
  use <- bool.guard(
    when: string.trim(prompt) == "" || string.length(prompt) > prompt_limit,
    return: Error(Unsendable),
  )
  use <- flat_price.once(
    meter,
    command,
    model: drawer.model,
    price_version: drawer.price_version,
    price: drawer.price,
    digest: "prompt/" <> digest(prompt),
  )
  use content <- result.try(
    drawer.send(prompt) |> result.map_error(flat_price.failure),
  )
  use extension <- result.map(case drawer.made {
    Image -> image(content)
    Video -> film(content)
  })
  Drawn(content:, extension:)
}

fn digest(prompt: String) -> String {
  crypto.hash(crypto.Sha256, <<prompt:utf8>>) |> bit_array.base16_encode
}

fn image(content: BitArray) -> Result(String, domain.Failure) {
  use <- bool.guard(
    when: bit_array.byte_size(content) > image_limit,
    return: Error(domain.Lost("image_too_large")),
  )
  case content {
    <<0x89, "PNG\r\n":utf8, 0x1A, "\n":utf8, _:bytes>> -> Ok("png")
    <<0xFF, 0xD8, 0xFF, _:bytes>> -> Ok("jpg")
    <<"RIFF":utf8, _:bytes-size(4), "WEBP":utf8, _:bytes>> -> Ok("webp")
    _ -> Error(domain.Lost("not_an_image"))
  }
}

fn film(content: BitArray) -> Result(String, domain.Failure) {
  use <- bool.guard(
    when: bit_array.byte_size(content) > video.byte_limit,
    return: Error(domain.Lost("video_too_large")),
  )
  case video.read(content) {
    Ok(video) -> Ok(video.extension)
    Error(video.NotAVideo) -> Error(domain.Lost("not_a_video"))
  }
}
