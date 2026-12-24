//// What counts as an image and how much of them a turn may keep. Pure. The
//// first bytes decide, never a file name; the pixels are not decoded.

import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/string

/// The table has the same limit.
pub const byte_limit = 2_000_000

/// Every request sends all images that the model still sees. A provider may
/// take fewer of the largest ones; then the model has to remove results.
pub const turn_limit = 10

pub type Image {
  Image(sha256: String, media_type: String, content: BitArray)
}

/// The first bytes are none of the formats that a model may see.
pub type UnknownFormat {
  UnknownFormat
}

pub fn media_type(content: BitArray) -> Result(String, UnknownFormat) {
  case content {
    <<0x89, "PNG\r\n":utf8, 0x1A, "\n":utf8, _:bytes>> -> Ok("image/png")
    <<0xFF, 0xD8, 0xFF, _:bytes>> -> Ok("image/jpeg")
    <<"GIF87a":utf8, _:bytes>> | <<"GIF89a":utf8, _:bytes>> -> Ok("image/gif")
    <<"RIFF":utf8, _:bytes-size(4), "WEBP":utf8, _:bytes>> -> Ok("image/webp")
    _ -> Error(UnknownFormat)
  }
}

pub fn sha256(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn is_name(text: String) -> Bool {
  string.length(text) == 64
  && list.all(string.to_graphemes(text), string.contains("0123456789abcdef", _))
}
