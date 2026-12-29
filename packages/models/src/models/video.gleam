//// Which video files are made and watched, by their first bytes. Pure.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/result

/// Bytes of a video, the limit of a file of a conversation.
pub const byte_limit = 10_000_000

pub type Video {
  Video(extension: String, media_type: String)
}

pub type NotAVideo {
  NotAVideo
}

/// Files of the same container that hold pictures or sound alone: HEIC and
/// AVIF, raw photos of Canon, and what Apple calls its recordings and books.
const other_brands = [
  "heic", "heix", "heim", "heis", "hevc", "hevx", "hevm", "hevs", "mif1", "msf1",
  "miaf", "avif", "avis", "crx ", "M4A ", "M4B ", "M4P ", "F4A ", "F4B ",
]

pub fn read(content: BitArray) -> Result(Video, NotAVideo) {
  case content {
    <<_:bytes-size(4), "ftyp":utf8, brand:bytes-size(4), _:bytes>> -> {
      let other =
        list.any(other_brands, fn(name) { <<name:utf8>> == brand })
        || only_sound(content)
      case other, brand {
        True, _ -> Error(NotAVideo)
        False, <<"qt":utf8, _:bytes>> -> Ok(Video("mov", "video/quicktime"))
        False, _ -> Ok(Video("mp4", "video/mp4"))
      }
    }
    <<0x1A, 0x45, 0xDF, 0xA3, _:bytes>> -> Ok(Video("webm", "video/webm"))
    _ -> Error(NotAVideo)
  }
}

/// Whether the file names a track of sound and none of a picture. One whose
/// tracks are not found is not judged.
fn only_sound(content: BitArray) -> Bool {
  let moov = tracks(content)
  has_track(moov, <<"soun":utf8>>) && !has_track(moov, <<"vide":utf8>>)
}

/// The box `moov`, which describes the tracks; empty when it is not there.
fn tracks(boxes: BitArray) -> BitArray {
  let #(size, head) = case boxes {
    // The size stands after the name, or the box goes on to the end.
    <<1:32, _:bytes-size(4), size:64, _:bytes>> -> #(size, 16)
    <<0:32, _:bytes>> -> #(bit_array.byte_size(boxes), 8)
    <<size:32, _:bytes>> -> #(size, 8)
    _ -> #(0, 8)
  }
  let left = bit_array.byte_size(boxes) - size
  use <- bool.guard(size < head || left < 0, <<>>)
  case boxes {
    <<_:bytes-size(4), "moov":utf8, _:bytes>> ->
      bit_array.slice(boxes, 0, size) |> result.unwrap(<<>>)
    _ -> bit_array.slice(boxes, size, left) |> result.unwrap(<<>>) |> tracks
  }
}

/// A handler has its version and an empty field before the kind of its track.
fn has_track(moov: BitArray, kind: BitArray) -> Bool {
  case moov {
    <<"hdlr":utf8, _:bytes-size(8), found:bytes-size(4), _:bytes>>
      if found == kind
    -> True
    <<_, rest:bytes>> -> has_track(rest, kind)
    _ -> False
  }
}
