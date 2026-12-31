//// The calls of the Cloud API of WhatsApp. A request is sent once and no
//// redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import mattermost/rest.{type Failure}

const api = "https://graph.facebook.com/v26.0"

/// How every address of a file begins that the token may go to.
const files = "https://lookaside.fbsbx.com/"

const timeout_ms = 15_000

/// Longer for a file: it is sent whole.
const upload_timeout_ms = 60_000

/// Bytes of a file that the bot fetches, as everywhere.
const file_limit = 10_485_760

/// Bytes of a picture that WhatsApp takes.
const picture_limit = 5_242_880

/// Where the calls go, the access token and the id of the number of the bot,
/// and the approved template to send to an account outside the reply window.
pub type Cloud {
  Cloud(
    api: String,
    files: String,
    token: String,
    phone_id: String,
    template: Option(fn(String) -> #(String, String)),
  )
}

/// The bot against the addresses of Meta.
pub fn of_meta(
  token: String,
  phone_id: String,
  template: Option(fn(String) -> #(String, String)),
) -> Cloud {
  Cloud(api:, files:, token:, phone_id:, template:)
}

/// An account by its number, or by its id when WhatsApp keeps the number.
pub type To {
  Phone(number: String)
  User(id: String)
}

pub fn send_text(cloud: Cloud, to: To, body: String) -> Result(Nil, Failure) {
  let text =
    json.object([
      #("body", json.string(body)),
      // Without one nothing of an address is fetched or shown.
      #("preview_url", json.bool(False)),
    ])
  message(cloud, to, "text", text)
}

/// Buttons, each a label and what a press sends. A text beside them could have
/// only 1024 characters, so the text goes before them.
pub fn send_buttons(
  cloud: Cloud,
  to: To,
  buttons: List(#(String, String)),
) -> Result(Nil, Failure) {
  let labels = list.map(buttons, fn(button) { button.0 })
  let shown =
    json.array(buttons, fn(button) {
      json.object([
        #("type", json.string("reply")),
        #(
          "reply",
          json.object([
            #("id", json.string(button.1)),
            #("title", json.string(button.0)),
          ]),
        ),
      ])
    })
  message(
    cloud,
    to,
    "interactive",
    json.object([
      #("type", json.string("button")),
      #(
        "body",
        json.object([#("text", json.string(string.join(labels, " / ")))]),
      ),
      #("action", json.object([#("buttons", shown)])),
    ]),
  )
}

pub fn send_template(
  cloud: Cloud,
  to: To,
  name: String,
  language: String,
) -> Result(Nil, Failure) {
  let template =
    json.object([
      #("name", json.string(name)),
      #("language", json.object([#("code", json.string(language))])),
    ])
  message(cloud, to, "template", template)
}

fn message(
  cloud: Cloud,
  to: To,
  kind: String,
  content: Json,
) -> Result(Nil, Failure) {
  let to = case to {
    Phone(number:) -> #("to", json.string(number))
    User(id:) -> #("recipient", json.string(id))
  }
  let body =
    json.object([
      #("messaging_product", json.string("whatsapp")),
      to,
      #("type", json.string(kind)),
      #(kind, content),
    ])
    |> json.to_string
  post(
    cloud,
    "/messages",
    "application/json",
    bit_array.from_string(body),
    timeout_ms,
  )
  |> result.replace(Nil)
}

/// What WhatsApp shows a file as, and its media type; an error for a file that
/// it does not take.
fn form(name: String, bytes: Int) -> Result(#(String, String), Failure) {
  let extension =
    name
    |> string.split(".")
    |> list.last
    |> result.unwrap("")
    |> string.lowercase
  let picture = fn(mime) {
    case bytes > picture_limit {
      True -> Error(rest.Declined("a picture over 5 MB"))
      False -> Ok(#("image", mime))
    }
  }
  let document = fn(mime) { Ok(#("document", mime)) }
  let office = "application/vnd.openxmlformats-officedocument."
  case extension {
    "jpg" | "jpeg" -> picture("image/jpeg")
    "png" -> picture("image/png")
    "txt" | "md" | "csv" | "log" | "json" -> document("text/plain")
    "pdf" -> document("application/pdf")
    "doc" -> document("application/msword")
    "docx" -> document(office <> "wordprocessingml.document")
    "xls" -> document("application/vnd.ms-excel")
    "xlsx" -> document(office <> "spreadsheetml.sheet")
    "ppt" -> document("application/vnd.ms-powerpoint")
    "pptx" -> document(office <> "presentationml.presentation")
    _ -> Error(rest.Declined("a file of a type that WhatsApp does not take"))
  }
}

pub fn takes(name: String, content: BitArray) -> Result(Nil, Failure) {
  form(name, bit_array.byte_size(content)) |> result.replace(Nil)
}

/// Uploads a file and shows it in the chat.
pub fn send_file(
  cloud: Cloud,
  to: To,
  name: String,
  content: BitArray,
) -> Result(Nil, Failure) {
  use #(kind, mime) <- result.try(form(name, bit_array.byte_size(content)))
  use id <- result.try(upload(cloud, name, mime, content))
  let shown = case kind {
    "document" -> [#("id", json.string(id)), #("filename", json.string(name))]
    _ -> [#("id", json.string(id))]
  }
  message(cloud, to, kind, json.object(shown))
}

fn upload(
  cloud: Cloud,
  name: String,
  mime: String,
  content: BitArray,
) -> Result(String, Failure) {
  let boundary =
    "kumonren-" <> bit_array.base16_encode(crypto.strong_random_bytes(16))
  // The name stands in a quoted header.
  let name =
    list.fold(["\"", "\\", "\r", "\n"], name, fn(name, letter) {
      string.replace(name, letter, "_")
    })
  let head =
    "--"
    <> boundary
    <> "\r\nContent-Disposition: form-data; name=\"messaging_product\"\r\n\r\n"
    <> "whatsapp\r\n--"
    <> boundary
    <> "\r\nContent-Disposition: form-data; name=\"file\"; filename=\""
    <> name
    <> "\"\r\nContent-Type: "
    <> mime
    <> "\r\n\r\n"
  let body =
    bit_array.concat([
      bit_array.from_string(head),
      content,
      bit_array.from_string("\r\n--" <> boundary <> "--\r\n"),
    ])
  let content_type = "multipart/form-data; boundary=" <> boundary
  use reply <- result.try(post(
    cloud,
    "/media",
    content_type,
    body,
    upload_timeout_ms,
  ))
  rest.decoded(reply, decode.at(["id"], decode.string))
}

/// The content of a file that was sent to the bot; `None` if WhatsApp does not
/// have it any more.
pub fn file(
  cloud: Cloud,
  media_id: String,
) -> Result(Option(BitArray), Failure) {
  use id <- result.try(rest.identifier(media_id))
  let url = cloud.api <> "/" <> id <> "?phone_number_id=" <> cloud.phone_id
  let found = rest.get(url, cloud.token) |> rest.answer
  // Meta keeps a file for 30 days.
  use <- bool.guard(
    found == Error(rest.Refused(400)) || found == Error(rest.Refused(404)),
    Ok(None),
  )
  use body <- result.try(found)
  let size =
    decode.one_of(decode.int, [
      decode.then(decode.string, fn(text) {
        case int.parse(text) {
          Ok(bytes) -> decode.success(bytes)
          Error(Nil) -> decode.failure(0, "a number")
        }
      }),
    ])
  let media = {
    use address <- decode.field("url", decode.string)
    use bytes <- decode.field("file_size", size)
    decode.success(#(address, bytes))
  }
  use #(address, bytes) <- result.try(rest.decoded(body, media))
  use <- bool.guard(bytes > file_limit, Error(rest.OverLimit))
  use <- bool.guard(
    !string.starts_with(address, cloud.files),
    Error(rest.UnexpectedAddress),
  )
  rest.get_file(address, cloud.token)
}

fn post(
  cloud: Cloud,
  path: String,
  content_type: String,
  body: BitArray,
  timeout: Int,
) -> Result(BitArray, Failure) {
  ffi.http_post(
    url: cloud.api <> "/" <> cloud.phone_id <> path,
    headers: [
      #("authorization", "Bearer " <> cloud.token),
      #("connection", "close"),
    ],
    content_type:,
    body:,
    timeout_ms: timeout,
  )
  |> rest.answer
}
