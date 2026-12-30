//// The reply prefix used to avoid printing the same final text twice.

import gleam/bit_array
import gleam/result
import gleam/string

pub opaque type Reply {
  Reply(prefix: String, bytes: Int, bounded: Bool)
}

pub const empty = Reply("", 0, False)

pub fn bounded() -> Reply {
  Reply("", 0, True)
}

pub fn reset(reply: Reply) -> Reply {
  Reply("", 0, reply.bounded)
}

pub fn has_text(reply: Reply) -> Bool {
  reply.bytes != 0
}

pub fn append(reply: Reply, text: String) -> Reply {
  let bytes = reply.bytes + bit_array.byte_size(<<text:utf8>>)
  case reply.bounded && bytes > 8192 {
    True -> Reply(..reply, bytes:)
    False -> Reply(..reply, prefix: reply.prefix <> text, bytes:)
  }
}

pub fn unsaid(reply: Reply, answer: String) -> String {
  case reply.bytes, string.starts_with(answer, reply.prefix) {
    0, _ -> answer
    _, False -> "\n" <> answer
    _, True -> {
      let size = bit_array.byte_size(<<answer:utf8>>)
      case reply.bytes == bit_array.byte_size(<<reply.prefix:utf8>>) {
        True -> string.drop_start(answer, string.length(reply.prefix))
        False if reply.bytes > size -> "\n" <> answer
        False ->
          bit_array.slice(<<answer:utf8>>, reply.bytes, size - reply.bytes)
          |> result.try(bit_array.to_string)
          |> result.lazy_unwrap(fn() { "\n" <> answer })
      }
    }
  }
}
