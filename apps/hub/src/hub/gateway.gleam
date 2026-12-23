//// The stand-in for the MCP gateway: one POST to the receiver of `send`. It is
//// sent once, without a redirect or a retry.

import ffi
import gleam/bit_array
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Sends a body. The reply body after a 2xx status, or an error when nobody
/// knows whether the receiver got it.
pub type Gateway =
  fn(String) -> Result(String, Nil)

/// The longest a person or a model waits for the receiver.
const timeout_ms = 30_000

/// Bytes of a reply that go to the model.
const reply_limit = 20_000

/// The setting, if it is there: a URL with a host and without a query.
pub fn url(setting: Result(String, Nil)) -> Result(Option(String), Nil) {
  case setting {
    Error(Nil) | Ok("") -> Ok(None)
    Ok(url) ->
      case request.to(url) {
        Ok(base) if base.host != "" && base.query == None -> Ok(Some(url))
        _ -> Error(Nil)
      }
  }
}

pub fn http(url: String) -> Gateway {
  fn(body) {
    case
      ffi.http_post(
        url:,
        headers: [#("connection", "close")],
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      Ok(#(status, _, reply)) if status >= 200 && status < 300 -> Ok(text(reply))
      _ -> Error(Nil)
    }
  }
}

/// The call succeeded, whatever the reply holds.
fn text(reply: BitArray) -> String {
  let size = bit_array.byte_size(reply)
  case bit_array.to_string(reply) {
    Ok(text) if size <= reply_limit -> string.replace(text, "\u{0000}", "")
    _ -> "sent; the reply of the receiver is too long or not text"
  }
}

/// Whether the text has a character that a person does not see, or that changes
/// the order of what they see.
pub fn hides(text: String) -> Bool {
  string.to_utf_codepoints(text)
  |> list.any(fn(point) { unseen(string.utf_codepoint_to_int(point)) })
}

fn unseen(code: Int) -> Bool {
  case code {
    // Tab, line feed and carriage return are seen as space.
    9 | 10 | 13 -> False
    0x061C | 0x200B | 0x200E | 0x200F | 0xFEFF -> True
    _ ->
      code < 32
      || { code >= 0x7F && code <= 0x9F }
      || { code >= 0x2028 && code <= 0x202E }
      || { code >= 0x2060 && code <= 0x206F }
      || { code >= 0xE0000 && code <= 0xE007F }
      || { code >= 0xE0100 && code <= 0xE01EF }
  }
}
