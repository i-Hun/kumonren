//// What an activity of the Bot Framework says, and whether the bot reads it:
//// only what a person of the one tenant writes in their personal chat with it.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Teams, as the Bot Framework names the channel.
pub const channel = "msteams"

/// What is in every activity, whatever it is about. An absent field is empty.
pub type Activity {
  Activity(
    kind: String,
    id: String,
    service_url: String,
    channel_id: String,
    conversation: String,
    conversation_type: String,
    tenant: String,
    /// The id of the person in the directory of their company.
    account: String,
    /// What happened to a message that was written before.
    event: String,
    text: String,
    /// The names of what is attached.
    files: List(String),
  )
}

pub type News {
  Posted(
    post_id: String,
    channel_id: String,
    conversation: String,
    user_id: String,
    message: String,
    files: List(String),
  )
  Edited(post_id: String, message: String)
  Deleted(post_id: String)
  Nothing
}

/// A name of an attached file, to tell the files of a message apart.
pub fn file_id(post_id: String, index: Int) -> String {
  post_id <> "-" <> int.to_string(index)
}

pub fn read(body: BitArray) -> Result(Activity, json.DecodeError) {
  json.parse_bits(body, decoder())
}

pub fn news(activity: Activity, tenant tenant: String) -> News {
  let theirs =
    activity.channel_id == channel
    && activity.conversation_type == "personal"
    && activity.tenant == tenant
    && is_directory_id(activity.account)
    && activity.conversation != ""
    && activity.id != ""
  // Both go into keys of records, which take few characters and 64 of them,
  // and Teams has longer ids.
  let post_id = name(activity.conversation <> "\n" <> activity.id)
  case theirs, activity.kind, activity.event {
    True, "message", _ ->
      case string.trim(activity.text), activity.files {
        "", [] -> Nothing
        message, files ->
          Posted(
            post_id:,
            channel_id: name(activity.conversation),
            conversation: activity.conversation,
            user_id: activity.account,
            message:,
            files:,
          )
      }
    True, "messageUpdate", "editMessage" ->
      Edited(post_id:, message: string.trim(activity.text))
    True, "messageDelete", _ -> Deleted(post_id:)
    _, _, _ -> Nothing
  }
}

fn name(of: String) -> String {
  let digest = crypto.hash(crypto.Sha256, bit_array.from_string(of))
  let short = bit_array.slice(digest, 0, 16) |> result.unwrap(digest)
  "teams-" <> string.lowercase(bit_array.base16_encode(short))
}

/// Letters, digits and `-`, as a directory of Microsoft writes its ids.
fn is_directory_id(value: String) -> Bool {
  value != ""
  && string.to_graphemes(value)
  |> list.all(string.contains("0123456789abcdefABCDEF-", _))
}

fn text(field: String, next: fn(String) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(field, "", or_empty(), next)
}

/// Teams writes `null` for some fields that it does not fill.
fn or_empty() -> Decoder(String) {
  decode.optional(decode.string)
  |> decode.map(fn(found) { option.unwrap(found, "") })
}

fn at(path: List(String), next: fn(String) -> Decoder(a)) -> Decoder(a) {
  decode.then(decode.optionally_at(path, "", or_empty()), next)
}

fn inside(field: String) -> Decoder(String) {
  use found <- decode.optional_field(field, "", or_empty())
  decode.success(found)
}

/// An attached file, or nothing for the copy of the text as HTML that Teams
/// attaches to a message with formatting.
fn attachment() -> Decoder(Option(String)) {
  use content_type <- text("contentType")
  use name <- text("name")
  case content_type, name {
    "text/html", _ -> decode.success(None)
    _, "" -> decode.success(Some("a file"))
    _, name -> decode.success(Some(name))
  }
}

fn decoder() -> Decoder(Activity) {
  use kind <- decode.field("type", decode.string)
  use id <- text("id")
  use service_url <- decode.field("serviceUrl", decode.string)
  use channel_id <- decode.field("channelId", decode.string)
  use body <- text("text")
  use conversation <- at(["conversation", "id"])
  use conversation_type <- at(["conversation", "conversationType"])
  use tenant <- at(["channelData", "tenant", "id"])
  use event <- at(["channelData", "eventType"])
  use account <- decode.optional_field("from", "", inside("aadObjectId"))
  use files <- decode.optional_field("attachments", [], {
    decode.list(attachment())
  })
  let files = option.values(files)
  decode.success(Activity(
    kind:,
    id:,
    service_url:,
    channel_id:,
    conversation:,
    conversation_type:,
    tenant:,
    account:,
    event:,
    text: body,
    files:,
  ))
}
