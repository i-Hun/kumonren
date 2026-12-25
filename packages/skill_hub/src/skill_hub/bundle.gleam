//// The files of a skill as one text, the way the registry stores a version:
//// one digest covers every file, and a version is saved whole or not at all.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import skill_hub/domain.{type File, File}

/// A stored version never changes, so a new layout needs a new number here and
/// a reader for the old one.
const format = 1

/// The order of the files does not matter: equal files give an equal text.
pub fn encode(files: List(File)) -> String {
  let files = list.sort(files, fn(a, b) { string.compare(a.path, b.path) })
  json.object([
    #("format", json.int(format)),
    #(
      "files",
      json.array(files, fn(file) {
        json.object([
          #("path", json.string(file.path)),
          #("text", json.string(file.text)),
        ])
      }),
    ),
  ])
  |> json.to_string
}

/// The digest of a stored text, as the registry counts it.
pub fn sha256(text: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(text))
  |> bit_array.base16_encode
  |> string.lowercase
}

/// Why a stored text is no bundle of files.
pub type DecodeError {
  NotABundle(error: json.DecodeError)
  OtherFormat(number: Int)
}

/// The files as they were saved. They are not checked here.
pub fn decode(text: String) -> Result(List(File), DecodeError) {
  let file = {
    use path <- decode.field("path", decode.string)
    use text <- decode.field("text", decode.string)
    decode.success(File(path:, text:))
  }
  let bundle = {
    use found <- decode.field("format", decode.int)
    use files <- decode.field("files", decode.list(file))
    decode.success(#(found, files))
  }
  use #(found, files) <- result.try(
    json.parse(text, bundle) |> result.map_error(NotABundle),
  )
  use <- bool.guard(when: found != format, return: Error(OtherFormat(found)))
  Ok(files)
}
