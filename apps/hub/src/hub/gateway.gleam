//// The stand-in for the MCP gateway: one POST to the receiver of `send`. It is
//// sent once, without a redirect or a retry.

import ffi
import gleam/bit_array
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Sends a body. What the model hears after a 2xx status.
pub type Gateway {
  Gateway(url: String, post: fn(String) -> Result(String, SendError))
}

/// After each of them nobody knows whether the receiver got the body.
pub type SendError {
  OtherStatus(status: Int)
  NoReply(ffi.HttpFailure)
}

/// Why the setting names no receiver.
pub type UrlError {
  /// It has no host or it has a query.
  NotAReceiver(url: String)
}

/// The longest a person or a model waits for the receiver.
pub const timeout_ms = 30_000

/// The setting, if it is there: a URL with a host and without a query.
pub fn url(setting: Option(String)) -> Result(Option(String), UrlError) {
  case setting {
    None | Some("") -> Ok(None)
    Some(url) ->
      case request.to(url) {
        Ok(base) if base.host != "" && base.query == None -> Ok(Some(url))
        _ -> Error(NotAReceiver(url))
      }
  }
}

/// The reply of the receiver stays here: no schema says which of its fields the
/// model may see.
pub fn http(url: String) -> Gateway {
  use body <- Gateway(url)
  case
    ffi.http_post(
      url:,
      headers: [#("connection", "close")],
      content_type: "application/json",
      body: bit_array.from_string(body),
      timeout_ms:,
    )
  {
    Ok(#(status, _, _)) if status >= 200 && status < 300 -> Ok("sent")
    Ok(#(status, _, _)) -> Error(OtherStatus(status))
    Error(failure) -> Error(NoReply(failure))
  }
}

/// Whether the text has a character that a person does not see, or that changes
/// the order of what they see.
pub fn hides(text: String) -> Bool {
  string.to_utf_codepoints(text)
  |> list.any(fn(point) { unseen(string.utf_codepoint_to_int(point)) })
}

/// Controls, line separators and Unicode's Default_Ignorable_Code_Point, with
/// the interlinear annotation marks. Emoji lose their variation selector and
/// joiner too: the model can send them without.
fn unseen(code: Int) -> Bool {
  case code {
    // Tab, line feed and carriage return are seen as space.
    9 | 10 | 13 -> False
    0x00AD | 0x034F | 0x061C | 0x3164 | 0xFEFF | 0xFFA0 -> True
    _ ->
      code < 32
      || { code >= 0x7F && code <= 0x9F }
      || { code >= 0x115F && code <= 0x1160 }
      || { code >= 0x17B4 && code <= 0x17B5 }
      || { code >= 0x180B && code <= 0x180F }
      || { code >= 0x200B && code <= 0x200F }
      || { code >= 0x2028 && code <= 0x202E }
      || { code >= 0x2060 && code <= 0x206F }
      || { code >= 0xFE00 && code <= 0xFE0F }
      || { code >= 0xFFF0 && code <= 0xFFFB }
      || { code >= 0x1BCA0 && code <= 0x1BCA3 }
      || { code >= 0x1D173 && code <= 0x1D17A }
      || { code >= 0xE0000 && code <= 0xE0FFF }
  }
}
