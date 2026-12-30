//// `zlib` with a limit on what comes out: a small archive can hold gigabytes,
//// so the output is counted while it grows.

import exception
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/list

type Stream

pub type Failure {
  /// More than the limit came out.
  PastLimit
  /// The stream is broken or cut off.
  Corrupt
}

/// `gzip` says whether the bytes start with a gzip header; without it they are
/// raw deflate, as inside a ZIP file.
pub fn inflate(
  bytes: BitArray,
  gzip gzip: Bool,
  limit limit: Int,
) -> Result(BitArray, Failure) {
  let window = case gzip {
    True -> 31
    False -> -15
  }
  start(bytes, window, atom.create("cut"), limit)
}

pub fn single_gzip(bytes: BitArray, limit: Int) -> Result(BitArray, Failure) {
  start(bytes, 31, atom.create("error"), limit)
}

fn start(
  bytes: BitArray,
  window: Int,
  end_of_stream: Atom,
  limit: Int,
) -> Result(BitArray, Failure) {
  let stream = open()
  use <- exception.defer(fn() { close(stream) })
  let taken =
    exception.rescue(fn() {
      inflate_init(stream, window, end_of_stream)
      take(stream, safe_inflate(stream, bytes), [], limit)
    })
  case taken {
    Ok(taken) -> taken
    Error(_) -> Error(Corrupt)
  }
}

fn take(
  stream: Stream,
  step: #(Atom, List(BitArray)),
  taken: List(BitArray),
  left: Int,
) -> Result(BitArray, Failure) {
  let #(state, parts) = step
  // An output list may nest; flattening it first gives its size.
  let part = to_binary(parts)
  let left = left - bit_array.byte_size(part)
  let taken = [part, ..taken]
  case left < 0, atom.to_string(state) {
    True, _ -> Error(PastLimit)
    False, "continue" -> take(stream, safe_inflate(stream, <<>>), taken, left)
    False, _ -> {
      // Fails when the stream was cut off before its end.
      inflate_end(stream)
      Ok(bit_array.concat(list.reverse(taken)))
    }
  }
}

@external(erlang, "zlib", "open")
fn open() -> Stream

@external(erlang, "zlib", "close")
fn close(stream: Stream) -> Dynamic

@external(erlang, "zlib", "inflateInit")
fn inflate_init(
  stream: Stream,
  window_bits: Int,
  end_of_stream: Atom,
) -> Dynamic

@external(erlang, "zlib", "inflateEnd")
fn inflate_end(stream: Stream) -> Dynamic

@external(erlang, "zlib", "safeInflate")
fn safe_inflate(stream: Stream, bytes: BitArray) -> #(Atom, List(BitArray))

@external(erlang, "erlang", "iolist_to_binary")
fn to_binary(parts: List(BitArray)) -> BitArray
