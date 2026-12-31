//// The hub can attest to a chat opening; a model or tool cannot set this.

import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Request {
  Select(commit: String)
  Off
  Invalid
}

pub type Worktree {
  Worktree(conversation: String, request: Option(Request))
}

pub fn from_claim(next: fn(Option(Worktree)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field("worktree", None, decode.optional(decoder()), next)
}

fn decoder() -> Decoder(Worktree) {
  use key <- decode.field("conversation", decode.string)
  use command <- decode.optional_field(
    "command",
    None,
    decode.optional(decode.string),
  )
  case hex(key, 64) {
    True -> decode.success(Worktree(key, option.map(command, parse)))
    False -> decode.failure(Worktree("", None), "a conversation digest")
  }
}

fn parse(command: String) -> Request {
  case command {
    "/worktree off" -> Off
    "/worktree " <> commit ->
      case hex(commit, 40) {
        True -> Select(commit)
        False -> Invalid
      }
    _ -> Invalid
  }
}

fn hex(value: String, size: Int) -> Bool {
  string.code_unit_size(value) == size
  && value == string.lowercase(value)
  && result.is_ok(bit_array.base16_decode(value))
}

pub fn requested(worktree: Option(Worktree)) -> Option(#(String, Request)) {
  case worktree {
    Some(Worktree(key, Some(request))) -> Some(#(key, request))
    Some(Worktree(_, None)) | None -> None
  }
}
