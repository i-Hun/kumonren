//// A gzip-compressed tar archive, with the long names of GNU and pax.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import skill_hub

const block = 512

/// In bytes, of one extended header and of one long name of GNU.
const pax_limit = 65_536

const name_limit = 4096

pub fn read(
  bytes: BitArray,
  limit limit: Int,
  entries entries: Int,
) -> Result(List(skill_hub.Entry), String) {
  use tar <- result.try(
    ffi.inflate(bytes, True, limit)
    |> result.map_error(fn(problem) {
      case problem {
        "too_large" -> "too_large"
        _ -> "corrupt_archive"
      }
    }),
  )
  next(tar, None, [], entries)
}

/// `long` is the name that the entry before gave for this one.
fn next(
  tar: BitArray,
  long: Option(String),
  found: List(skill_hub.Entry),
  left: Int,
) -> Result(List(skill_hub.Entry), String) {
  case tar {
    <<>> -> Ok(list.reverse(found))
    <<header:bytes-size(block), rest:bytes>> ->
      case header {
        <<0, _:bytes>> -> Ok(list.reverse(found))
        _ -> {
          use #(name, size, kind) <- result.try(parse(header))
          let padded = { size + block - 1 } / block * block
          case rest {
            <<body:bytes-size(size), _:bytes>> -> {
              use after <- result.try(
                bit_array.slice(
                  rest,
                  padded,
                  bit_array.byte_size(rest) - padded,
                )
                |> result.replace_error("corrupt_archive"),
              )
              let name = option.unwrap(long, name)
              case kind {
                // A header of pax for the entry that follows.
                "x" -> {
                  use long <- result.try(pax_path(body))
                  next(after, long, found, left)
                }
                // GNU: the body is the name.
                "L" -> {
                  use <- bool.guard(
                    when: size > name_limit,
                    return: Error("unsupported_archive"),
                  )
                  next(after, Some(until_zero(body)), found, left)
                }
                // For the whole archive; GitHub writes the commit there.
                "g" | "K" -> next(after, long, found, left)
                "5" -> next(after, None, found, left)
                _ -> {
                  use <- bool.guard(
                    when: left == 0,
                    return: Error("too_many_files"),
                  )
                  let entry = case kind {
                    "0" | "" | "7" -> skill_hub.file_entry(name, body)
                    _ -> skill_hub.link_entry(name)
                  }
                  // An old archive marks a directory only by the slash.
                  case string.ends_with(name, "/") {
                    True -> next(after, None, found, left)
                    False -> next(after, None, [entry, ..found], left - 1)
                  }
                }
              }
            }
            _ -> Error("corrupt_archive")
          }
        }
      }
    _ -> Error("corrupt_archive")
  }
}

/// The name, the size and the type of one header.
fn parse(header: BitArray) -> Result(#(String, Int, String), String) {
  case header {
    <<
      name:bytes-size(100),
      _:bytes-size(24),
      size:bytes-size(12),
      _:bytes-size(20),
      kind:bytes-size(1),
      _:bytes-size(100),
      magic:bytes-size(6),
      _:bytes-size(82),
      prefix:bytes-size(155),
      _:bytes,
    >> -> {
      let name = until_zero(name)
      let name = case magic, until_zero(prefix) {
        <<"ustar":utf8, 0>>, prefix if prefix != "" -> prefix <> "/" <> name
        _, _ -> name
      }
      use size <- result.try(
        int.base_parse(string.trim(until_zero(size)), 8)
        |> result.replace_error("corrupt_archive"),
      )
      use <- bool.guard(when: size < 0, return: Error("corrupt_archive"))
      Ok(#(name, size, until_zero(kind)))
    }
    _ -> Error("corrupt_archive")
  }
}

/// The text up to the first zero byte. Bytes that are no UTF-8 become a name
/// that no package may have.
fn until_zero(bytes: BitArray) -> String {
  let length = zero_at(bytes, 0)
  bit_array.slice(bytes, 0, length)
  |> result.try(bit_array.to_string)
  |> result.unwrap("\u{0}")
}

fn zero_at(bytes: BitArray, at: Int) -> Int {
  case bytes {
    <<0, _:bytes>> | <<>> -> at
    <<_, rest:bytes>> -> zero_at(rest, at + 1)
    _ -> at
  }
}

/// `path` of the records `"LENGTH key=value\n"`, read by their lengths: other
/// records may hold any bytes. Another size than the header says is not read:
/// no file that a package may hold needs one.
fn pax_path(body: BitArray) -> Result(Option(String), String) {
  use <- bool.guard(
    when: bit_array.byte_size(body) > pax_limit,
    return: Error("unsupported_archive"),
  )
  records(body, None)
}

fn records(
  body: BitArray,
  path: Option(String),
) -> Result(Option(String), String) {
  use <- bool.guard(when: body == <<>>, return: Ok(path))
  use #(length, digits) <- result.try(length(body, 0, 0))
  let size = bit_array.byte_size(body)
  // The record ends with a line break, after its digits, a space and "=".
  use <- bool.guard(
    when: length > size || length < digits + 3,
    return: Error("corrupt_archive"),
  )
  let record = bit_array.slice(body, digits + 1, length - digits - 2)
  let rest = bit_array.slice(body, length, size - length)
  case record, rest {
    Ok(<<"size=":utf8, _:bytes>>), _ -> Error("unsupported_archive")
    Ok(<<"path=":utf8, value:bytes>>), Ok(rest) -> {
      use value <- result.try(
        bit_array.to_string(value) |> result.replace_error("corrupt_archive"),
      )
      records(rest, Some(value))
    }
    Ok(_), Ok(rest) -> records(rest, path)
    _, _ -> Error("corrupt_archive")
  }
}

/// The number before the first space, and how many digits it has.
fn length(
  body: BitArray,
  number: Int,
  digits: Int,
) -> Result(#(Int, Int), String) {
  case body {
    <<" ":utf8, _:bytes>> if digits > 0 -> Ok(#(number, digits))
    <<digit, rest:bytes>> if digit >= 48 && digit <= 57 && digits < 9 ->
      length(rest, number * 10 + digit - 48, digits + 1)
    _ -> Error("corrupt_archive")
  }
}
