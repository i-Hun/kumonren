//// ZIP and tar.gz archives for tests, written by hand: stored, not packed.

import gleam/bit_array
import gleam/crypto
import gleam/http.{type Method, Get, Post}
import gleam/http/request
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import hub/support
import wisp.{type Request}
import wisp/simulate

pub fn instructions(name: String) -> String {
  "---\nname: " <> name <> "\ndescription: Does " <> name <> ".\n---\nSteps.\n"
}

/// The second value marks a symbolic link.
pub type Item {
  Item(name: String, content: BitArray, link: Bool)
}

pub fn item(name: String, text: String) -> Item {
  Item(name, bit_array.from_string(text), False)
}

/// A request about the imports of `scope`, as the local user.
pub fn call(method: Method, scope: String) -> Request {
  simulate.request(method, "/api/v1/skill-imports")
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> request.set_query([#("scope", scope)])
}

pub fn upload(scope: String, archive: BitArray) -> Request {
  call(Post, scope)
  |> simulate.json_body(
    json.object([
      #("archive", json.string(bit_array.base64_encode(archive, True))),
    ]),
  )
}

pub fn from_git(scope: String, url: String, commit: String) -> Request {
  call(Post, scope)
  |> simulate.json_body(
    json.object([
      #("url", json.string(url)),
      #("commit", json.string(commit)),
    ]),
  )
}

pub fn imports(scope: String) -> Request {
  call(Get, scope)
}

/// A name that no other test run uses, so that no draft stands.
pub fn fresh() -> String {
  "i-"
  <> string.lowercase(bit_array.base16_encode(crypto.strong_random_bytes(8)))
}

pub fn zip(items: List(Item)) -> BitArray {
  let #(files, directory, offset) =
    list.fold(items, #(<<>>, <<>>, 0), fn(written, item) {
      let #(files, directory, offset) = written
      let name = bit_array.from_string(item.name)
      let size = bit_array.byte_size(item.content)
      let length = bit_array.byte_size(name)
      let local = <<
        "PK":utf8, 3, 4, 20:little-size(16), 0:size(64), 0:size(32),
        size:little-size(32), size:little-size(32), length:little-size(16),
        0:size(16), name:bits, item.content:bits,
      >>
      let entry =
        central(name, size, offset, case item.link {
          True -> 0o120777
          False -> 0o100644
        })
      #(
        <<files:bits, local:bits>>,
        <<directory:bits, entry:bits>>,
        offset + bit_array.byte_size(local),
      )
    })
  end(files, directory, list.length(items), offset)
}

/// One stored file that `times` entries of the directory point to.
pub fn overlapping(content: BitArray, times: Int) -> BitArray {
  let size = bit_array.byte_size(content)
  let local = <<
    "PK":utf8, 3, 4, 20:little-size(16), 0:size(64), 0:size(32),
    size:little-size(32), size:little-size(32), 1:little-size(16), 0:size(16),
    "a":utf8, content:bits,
  >>
  let directory =
    list.repeat(Nil, times)
    |> list.index_fold(<<>>, fn(directory, _, index) {
      let name = <<int.to_string(index):utf8>>
      <<directory:bits, central(name, size, 0, 0o100644):bits>>
    })
  end(local, directory, times, bit_array.byte_size(local))
}

fn central(name: BitArray, size: Int, offset: Int, mode: Int) -> BitArray {
  let length = bit_array.byte_size(name)
  <<
    "PK":utf8,
    1,
    2,
    20,
    3,
    20:little-size(16),
    0:size(16),
    0:size(16),
    0:size(32),
    0:size(32),
    size:little-size(32),
    size:little-size(32),
    length:little-size(16),
    0:size(16),
    0:size(16),
    0:size(32),
    { mode * 65_536 }:little-size(32),
    offset:little-size(32),
    name:bits,
  >>
}

fn end(
  files: BitArray,
  directory: BitArray,
  count: Int,
  offset: Int,
) -> BitArray {
  <<
    files:bits,
    directory:bits,
    "PK":utf8,
    5,
    6,
    0:size(32),
    count:little-size(16),
    count:little-size(16),
    { bit_array.byte_size(directory) }:little-size(32),
    offset:little-size(32),
    0:size(16),
  >>
}

pub fn tar_gz(items: List(Item)) -> BitArray {
  gzip(tar(items))
}

pub fn tar(items: List(Item)) -> BitArray {
  let blocks =
    list.fold(items, <<>>, fn(tar, item) {
      let #(kind, mode, link, body) = case
        item.link,
        string.ends_with(item.name, "/")
      {
        True, _ -> #("2", "0000777", "elsewhere", <<>>)
        False, True -> #("5", "0000755", "", <<>>)
        False, False -> #("0", "0000644", "", item.content)
      }
      let size = bit_array.byte_size(body)
      let before = <<
        padded(item.name, 100):bits,
        mode:utf8,
        0,
        "0000000":utf8,
        0,
        "0000000":utf8,
        0,
        octal(size, 11):utf8,
        0,
        "00000000000":utf8,
        0,
      >>
      let after = <<
        kind:utf8,
        padded(link, 100):bits,
        "ustar":utf8,
        0,
        "00":utf8,
        0:size({ 247 * 8 }),
      >>
      let checksum = tar_sum(before, tar_sum(after, 8 * 32))
      let header = <<before:bits, octal(checksum, 6):utf8, 0, 32, after:bits>>
      let fill = { 512 - size % 512 } % 512
      <<tar:bits, header:bits, body:bits, 0:size({ fill * 8 })>>
    })
  <<blocks:bits, 0:size({ 1024 * 8 })>>
}

fn octal(number: Int, digits: Int) -> String {
  string.pad_start(int.to_base8(number), digits, "0")
}

fn tar_sum(bytes: BitArray, sum: Int) -> Int {
  case bytes {
    <<byte, rest:bytes>> -> tar_sum(rest, sum + byte)
    _ -> sum
  }
}

fn padded(text: String, length: Int) -> BitArray {
  let fill = length - bit_array.byte_size(bit_array.from_string(text))
  <<text:utf8, 0:size({ fill * 8 })>>
}

/// Deflate in stored blocks, with the checksum that `zlib` verifies.
pub fn gzip(bytes: BitArray) -> BitArray {
  <<
    0x1f,
    0x8b,
    8,
    0,
    0:size(32),
    0,
    3,
    blocks(bytes):bits,
    { crc32(bytes, 0xffffffff) }:little-size(32),
    { bit_array.byte_size(bytes) }:little-size(32),
  >>
}

fn blocks(bytes: BitArray) -> BitArray {
  case bytes {
    <<head:bytes-size(65_535), rest:bytes>> -> <<
      0,
      0xff,
      0xff,
      0,
      0,
      head:bits,
      blocks(rest):bits,
    >>
    _ -> {
      let size = bit_array.byte_size(bytes)
      <<1, size:little-size(16), { 65_535 - size }:little-size(16), bytes:bits>>
    }
  }
}

fn crc32(bytes: BitArray, crc: Int) -> Int {
  case bytes {
    <<byte, rest:bytes>> -> {
      let crc =
        list.repeat(Nil, 8)
        |> list.fold(int.bitwise_exclusive_or(crc, byte), fn(crc, _) {
          let shifted = int.bitwise_shift_right(crc, 1)
          case int.bitwise_and(crc, 1) {
            1 -> int.bitwise_exclusive_or(shifted, 0xedb88320)
            _ -> shifted
          }
        })
      crc32(rest, crc)
    }
    _ -> int.bitwise_exclusive_or(crc, 0xffffffff)
  }
}
