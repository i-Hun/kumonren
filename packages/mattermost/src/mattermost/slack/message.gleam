//// Slack's message identity and the fields shared by the Web and Socket APIs.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/result
import gleam/string

/// Slack timestamps are unique only within their channel. The normalized id is
/// also a request key, so it cannot contain a dot.
pub fn id(channel: String, ts: String) -> String {
  channel <> "-" <> string.replace(ts, ".", "_")
}

pub fn human() -> Decoder(Bool) {
  use subtype <- decode.optional_field("subtype", "", decode.string)
  use bot <- decode.optional_field("bot_id", "", decode.string)
  use has_profile <- decode.optional_field(
    "bot_profile",
    False,
    decode.map(decode.dynamic, fn(_) { True }),
  )
  decode.success(case subtype {
    "" | "file_share" | "thread_broadcast" -> bot == "" && !has_profile
    _ -> False
  })
}

/// Slack sends decimal seconds. Keep all six places without a float round-trip.
pub fn micros(ts: String) -> Decoder(Int) {
  let #(seconds, fraction) =
    string.split_once(ts, ".") |> result.unwrap(#(ts, ""))
  let decimals = string.length(fraction)
  case int.parse(seconds), int.parse(string.pad_end(fraction, 6, "0")) {
    Ok(s), Ok(us) if s >= 0 && us >= 0 && decimals <= 6 ->
      decode.success(s * 1_000_000 + us)
    _, _ -> decode.failure(0, "a Slack timestamp")
  }
}

pub fn millis(ts: String) -> Decoder(Int) {
  decode.map(micros(ts), fn(us) { us / 1000 })
}
