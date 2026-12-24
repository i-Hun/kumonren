//// A ZIP archive, read from its central directory. ZIP64 and encryption are
//// refused: no package of this size needs them.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import skill_hub

/// The end record takes 22 bytes and a comment of at most this.
const comment_limit = 65_535

pub fn read(
  bytes: BitArray,
  limit limit: Int,
  entries entries: Int,
) -> Result(List(skill_hub.Entry), String) {
  let size = bit_array.byte_size(bytes)
  use #(count, at) <- result.try(end(
    bytes,
    size - 22,
    int.max(0, size - 22 - comment_limit),
  ))
  use <- bool.guard(when: count > entries, return: Error("too_many_files"))
  use directory <- result.try(from(bytes, at))
  central(bytes, directory, count, [], #(limit, size))
}

/// Looks backwards for the end record: the number of entries and where the
/// central directory starts.
fn end(bytes: BitArray, at: Int, first: Int) -> Result(#(Int, Int), String) {
  use <- bool.guard(when: at < first, return: Error("corrupt_archive"))
  case bit_array.slice(bytes, at, 22) {
    Ok(<<
      "PK":utf8,
      5,
      6,
      _:bytes-size(6),
      count:little-size(16),
      _:bytes-size(4),
      start:little-size(32),
      _:bytes,
    >>) -> {
      use <- bool.guard(
        when: count == 0xffff || start == 0xffffffff,
        return: Error("unsupported_archive"),
      )
      Ok(#(count, start))
    }
    _ -> end(bytes, at - 1, first)
  }
}

fn from(bytes: BitArray, at: Int) -> Result(BitArray, String) {
  bit_array.slice(bytes, at, bit_array.byte_size(bytes) - at)
  |> result.replace_error("corrupt_archive")
}

fn central(
  bytes: BitArray,
  directory: BitArray,
  count: Int,
  found: List(skill_hub.Entry),
  // The bytes that may still come out, and those that may still be read.
  budget: #(Int, Int),
) -> Result(List(skill_hub.Entry), String) {
  use <- bool.guard(when: count == 0, return: Ok(list.reverse(found)))
  case directory {
    <<
      "PK":utf8,
      1,
      2,
      made_by:little-size(16),
      _:bytes-size(2),
      flags:little-size(16),
      method:little-size(16),
      _:bytes-size(8),
      packed:little-size(32),
      _:bytes-size(4),
      name_length:little-size(16),
      extra_length:little-size(16),
      note_length:little-size(16),
      _:bytes-size(4),
      attributes:little-size(32),
      offset:little-size(32),
      name:bytes-size(name_length),
      _:bytes-size(extra_length),
      _:bytes-size(note_length),
      rest:bytes,
    >> -> {
      use <- bool.guard(
        when: int.bitwise_and(flags, 1) == 1,
        return: Error("unsupported_archive"),
      )
      use name <- result.try(
        bit_array.to_string(name) |> result.replace_error("corrupt_archive"),
      )
      case string.ends_with(name, "/") {
        True -> central(bytes, rest, count - 1, found, budget)
        False -> {
          // Unix keeps the type of a file in the upper half.
          let link =
            made_by / 256 == 3
            && int.bitwise_and(attributes / 65_536, 0o170000) == 0o120000
          case link {
            True -> {
              let found = [skill_hub.link_entry(name), ..found]
              central(bytes, rest, count - 1, found, budget)
            }
            False -> {
              let #(out, read) = budget
              // Entries that share their bytes would be read again and again.
              use <- bool.guard(
                when: packed > read,
                return: Error("corrupt_archive"),
              )
              use content <- result.try(content(
                bytes,
                offset,
                packed,
                method,
                out,
              ))
              let budget = #(out - bit_array.byte_size(content), read - packed)
              let found = [skill_hub.file_entry(name, content), ..found]
              central(bytes, rest, count - 1, found, budget)
            }
          }
        }
      }
    }
    _ -> Error("corrupt_archive")
  }
}

fn content(
  bytes: BitArray,
  offset: Int,
  packed: Int,
  method: Int,
  budget: Int,
) -> Result(BitArray, String) {
  use local <- result.try(from(bytes, offset))
  case local {
    <<
      "PK":utf8,
      3,
      4,
      _:bytes-size(22),
      name_length:little-size(16),
      extra_length:little-size(16),
      _:bytes-size(name_length),
      _:bytes-size(extra_length),
      data:bytes-size(packed),
      _:bytes,
    >> ->
      case method {
        0 ->
          case packed > budget {
            True -> Error("too_large")
            False -> Ok(data)
          }
        8 ->
          ffi.inflate(data, False, budget)
          |> result.map_error(fn(problem) {
            case problem {
              "too_large" -> "too_large"
              _ -> "corrupt_archive"
            }
          })
        _ -> Error("unsupported_archive")
      }
    _ -> Error("corrupt_archive")
  }
}
