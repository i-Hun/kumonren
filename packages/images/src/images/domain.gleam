//// What counts as an image and how much of them a turn may keep. Pure. The
//// first bytes decide, never a file name; the pixels are not decoded.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/result
import gleam/string

/// Bytes of one image.
pub const byte_limit = 2_000_000

/// Every request sends all images that the model still sees. A provider may
/// take fewer of the largest ones; then the model has to remove results.
pub const turn_limit = 10

/// An image that passed the check, under its digest.
pub type Image {
  Image(sha256: String, media_type: String, content: BitArray)
}

pub type Rejection {
  NotAnImage
  TooLarge
  TooMany
}

pub type Placement {
  There(Image)
  New(Image)
}

pub fn prepare(content: BitArray) -> Result(Image, Rejection) {
  use <- bool.guard(bit_array.byte_size(content) > byte_limit, Error(TooLarge))
  use media_type <- result.try(media_type(content))
  Ok(Image(sha256: sha256(content), media_type:, content:))
}

/// Existing images still fit when a turn is full.
pub fn placement(
  image: Image,
  names: List(String),
) -> Result(Placement, Rejection) {
  use <- bool.guard(list.contains(names, image.sha256), Ok(There(image)))
  use <- bool.guard(list.length(names) >= turn_limit, Error(TooMany))
  Ok(New(image))
}

/// Looks at the first bytes only: the rest may still be broken.
fn media_type(content: BitArray) -> Result(String, Rejection) {
  case content {
    <<0x89, "PNG\r\n":utf8, 0x1A, "\n":utf8, _:bytes>> -> Ok("image/png")
    <<0xFF, 0xD8, 0xFF, _:bytes>> -> Ok("image/jpeg")
    <<"GIF87a":utf8, _:bytes>> | <<"GIF89a":utf8, _:bytes>> -> Ok("image/gif")
    <<"RIFF":utf8, _:bytes-size(4), "WEBP":utf8, _:bytes>> -> Ok("image/webp")
    _ -> Error(NotAnImage)
  }
}

/// The digest in lower-case hex, which is the name of the image.
pub fn sha256(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// 64 characters of lower-case hex.
pub fn is_name(text: String) -> Bool {
  string.length(text) == 64
  && list.all(string.to_graphemes(text), string.contains("0123456789abcdef", _))
}
