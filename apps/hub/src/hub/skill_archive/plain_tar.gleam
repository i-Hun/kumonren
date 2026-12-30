//// The distribution format: one gzip member containing Git's ustar records.
//// Only Git's global comment and local long path need pax extensions.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/skill_archive/problem.{
  type Problem, Corrupt, TooManyFiles, Unsupported,
}

const block = 512

const block_bits = 4096

const pax_limit = 65_536

const path_limit = 4096

const global_pax = 103

const local_pax = 120

const directory = 53

const regular_file = 48

type Header {
  Header(name: BitArray, prefix: BitArray, mode: Int, size: Int, kind: Int)
}

pub fn read(
  bytes: BitArray,
  limit limit: Int,
  entries entries: Int,
  file file: fn(String, BitArray) -> entry,
) -> Result(List(entry), Problem) {
  use tar <- result.try(
    ffi.inflate_single_gzip(bytes, limit) |> result.map_error(problem.inflating),
  )
  next(tar, entries, True, None, [], file)
}

fn next(
  tar: BitArray,
  left: Int,
  first: Bool,
  path: Option(String),
  found: List(entry),
  file: fn(String, BitArray) -> entry,
) -> Result(List(entry), Problem) {
  case tar {
    <<0:size(block_bits), 0:size(block_bits), rest:bytes>> -> {
      case
        path == None && bit_array.byte_size(rest) % block == 0 && zeroes(rest)
      {
        True -> Ok(list.reverse(found))
        False -> Error(Corrupt)
      }
    }
    <<0:size(block_bits), _:bytes>> -> Error(Corrupt)
    <<header:bytes-size(block), rest:bytes>> -> {
      use <- bool.guard(left == 0, Error(TooManyFiles))
      use header <- result.try(parse_header(header))
      let size = header.size
      let padding = { block - size % block } % block
      case rest {
        <<body:bytes-size(size), pad:bytes-size(padding), after:bytes>> -> {
          use <- bool.guard(!zeroes(pad), Error(Corrupt))
          record(header, body, after, left - 1, first, path, found, file)
        }
        _ -> Error(Corrupt)
      }
    }
    _ -> Error(Corrupt)
  }
}

fn record(
  header: Header,
  body: BitArray,
  after: BitArray,
  left: Int,
  first: Bool,
  path: Option(String),
  found: List(entry),
  file: fn(String, BitArray) -> entry,
) -> Result(List(entry), Problem) {
  case header.kind, path {
    // Git writes the commit as a leading global comment.
    kind, None if first && kind == global_pax -> {
      use _ <- result.try(pax_value(body, <<"comment=":utf8>>))
      next(after, left, False, None, found, file)
    }
    // A local path must apply to the very next file or directory.
    kind, None if kind == local_pax -> {
      use bytes <- result.try(pax_value(body, <<"path=":utf8>>))
      use <- bool.guard(
        bit_array.byte_size(bytes) > path_limit,
        Error(Unsupported),
      )
      use path <- result.try(
        bit_array.to_string(bytes) |> result.replace_error(Corrupt),
      )
      use <- bool.guard(
        path == "" || string.contains(path, "\u{0}"),
        Error(Corrupt),
      )
      next(after, left, False, Some(path), found, file)
    }
    kind, _ if kind == directory && header.size == 0 -> {
      use _ <- result.try(record_path(header, path))
      next(after, left, False, None, found, file)
    }
    kind, _ if kind == regular_file || kind == 0 -> {
      use <- bool.guard(
        int.bitwise_and(header.mode, 0o111) != 0,
        Error(Unsupported),
      )
      use name <- result.try(record_path(header, path))
      use <- bool.guard(string.ends_with(name, "/"), Error(Corrupt))
      next(after, left, False, None, [file(name, body), ..found], file)
    }
    _, _ -> Error(Unsupported)
  }
}

fn parse_header(header: BitArray) -> Result(Header, Problem) {
  case header {
    <<before:bytes-size(148), checksum:bytes-size(8), after:bytes>> -> {
      use checksum <- result.try(octal(checksum))
      // The unsigned checksum treats its own field as eight spaces.
      use <- bool.guard(
        checksum != sum(after, sum(before, 8 * 32)),
        Error(Corrupt),
      )
      case before, after {
        <<
          name:bytes-size(100),
          mode:bytes-size(8),
          _:bytes-size(16),
          size:bytes-size(12),
          _:bytes-size(12),
        >>,
          <<
            kind,
            _:bytes-size(100),
            "ustar":utf8,
            0,
            "00":utf8,
            _:bytes-size(80),
            prefix:bytes-size(155),
            _:bytes-size(12),
          >>
        -> {
          use mode <- result.try(octal(mode))
          use size <- result.try(octal(size))
          Ok(Header(name, prefix, mode, size, kind))
        }
        _, _ -> Error(Unsupported)
      }
    }
    _ -> Error(Corrupt)
  }
}

fn sum(bytes: BitArray, total: Int) -> Int {
  case bytes {
    <<byte, rest:bytes>> -> sum(rest, total + byte)
    _ -> total
  }
}

fn octal(bytes: BitArray) -> Result(Int, Problem) {
  case bytes {
    <<32, rest:bytes>> -> octal(rest)
    <<digit, rest:bytes>> if digit >= 48 && digit <= 55 ->
      octal_digits(rest, digit - 48)
    _ -> Error(Corrupt)
  }
}

fn octal_digits(bytes: BitArray, value: Int) -> Result(Int, Problem) {
  case bytes {
    <<digit, rest:bytes>> if digit >= 48 && digit <= 55 ->
      octal_digits(rest, value * 8 + digit - 48)
    _ -> octal_padding(bytes, value)
  }
}

fn octal_padding(bytes: BitArray, value: Int) -> Result(Int, Problem) {
  case bytes {
    <<>> -> Ok(value)
    <<byte, rest:bytes>> if byte == 0 || byte == 32 -> octal_padding(rest, value)
    _ -> Error(Corrupt)
  }
}

fn record_path(
  header: Header,
  path: Option(String),
) -> Result(String, Problem) {
  case path {
    Some(path) -> Ok(path)
    None -> {
      use name <- result.try(text(header.name))
      use <- bool.guard(name == "", Error(Corrupt))
      use prefix <- result.try(text(header.prefix))
      Ok(case prefix {
        "" -> name
        _ -> prefix <> "/" <> name
      })
    }
  }
}

fn text(bytes: BitArray) -> Result(String, Problem) {
  let length = text_size(bytes, 0)
  case bytes {
    <<text:bytes-size(length), padding:bytes>> -> {
      use <- bool.guard(!zeroes(padding), Error(Corrupt))
      bit_array.to_string(text) |> result.replace_error(Corrupt)
    }
    _ -> Error(Corrupt)
  }
}

fn text_size(bytes: BitArray, size: Int) -> Int {
  case bytes {
    <<0, _:bytes>> -> size
    <<_, rest:bytes>> -> text_size(rest, size + 1)
    _ -> size
  }
}

fn zeroes(bytes: BitArray) -> Bool {
  case bytes {
    <<0:size(64), rest:bytes>> | <<0, rest:bytes>> -> zeroes(rest)
    <<>> -> True
    _ -> False
  }
}

/// Accept one complete pax record: its own decimal length includes the line break.
fn pax_value(body: BitArray, key: BitArray) -> Result(BitArray, Problem) {
  let size = bit_array.byte_size(body)
  use <- bool.guard(size > pax_limit, Error(Unsupported))
  use #(length, record) <- result.try(pax_length(body, 0, 0))
  use <- bool.guard(length != size, Error(Corrupt))
  let payload_size = bit_array.byte_size(record) - 1
  let key_size = bit_array.byte_size(key)
  let value_size = payload_size - key_size
  case record {
    <<actual:bytes-size(key_size), value:bytes-size(value_size), 10>> ->
      case actual == key {
        True -> Ok(value)
        False -> Error(Unsupported)
      }
    <<_:bytes-size(payload_size), 10>> -> Error(Unsupported)
    _ -> Error(Corrupt)
  }
}

fn pax_length(
  bytes: BitArray,
  value: Int,
  digits: Int,
) -> Result(#(Int, BitArray), Problem) {
  case bytes {
    <<32, record:bytes>> if digits > 0 -> Ok(#(value, record))
    <<digit, rest:bytes>> if digit >= 48 && digit <= 57 && digits < 5 ->
      pax_length(rest, value * 10 + digit - 48, digits + 1)
    _ -> Error(Corrupt)
  }
}
