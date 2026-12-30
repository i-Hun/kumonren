//// The only control language accepted from the separate loop judge.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Verdict {
  Met
  Unmet
}

pub fn read(output: String) -> Option(Verdict) {
  let reply = {
    use text <- decode.field("content", decode.string)
    use calls <- decode.field("tool_calls", decode.list(decode.dynamic))
    use cut <- decode.optional_field("cut", False, decode.bool)
    decode.success(#(text, calls, cut))
  }
  case json.parse(output, reply) {
    Ok(#(text, [], False)) ->
      case string.trim(text) {
        "STOP" -> Some(Met)
        "CONTINUE" -> Some(Unmet)
        _ -> None
      }
    Ok(_) | Error(_) -> None
  }
}
