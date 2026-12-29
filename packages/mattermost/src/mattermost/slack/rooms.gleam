//// The Slack Web API for shared channels and thread context.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost/rest
import mattermost/slack/message
import mattermost/slack/text
import mattermost/slack/web

/// Missing channel scopes leave membership unknown, not empty.
pub fn channels(
  api: String,
  token: String,
  make: fn(String, String, Bool) -> a,
) -> Result(Option(List(a)), rest.Failure) {
  let one = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use private <- decode.field("is_private", decode.bool)
    decode.success(make(id, name, private))
  }
  let query = [
    #("types", "public_channel,private_channel"),
    #("exclude_archived", "true"),
    #("limit", "200"),
  ]
  case channel_pages(api, token, query, page("channels", one), "", []) {
    Ok(channels) -> Ok(Some(channels))
    Error(failure) ->
      case rest.refusal(failure) {
        Some("missing_scope") -> Ok(None)
        Some(_) | None -> Error(failure)
      }
  }
}

pub fn bot(api: String, token: String) -> Result(String, rest.Failure) {
  web.read(api, token, "auth.test", [], decode.at(["user_id"], decode.string))
}

type Build(a) =
  fn(String, String, String, String, Bool, Int, Int, Int) -> a

/// Slack returns replies from oldest to newest. Keep the root and the latest
/// replies through the mention, then return them in chronological order.
pub fn thread(
  api: String,
  token: String,
  room: String,
  root: String,
  latest: String,
  limit: Int,
  make: Build(a),
) -> Result(List(a), rest.Failure) {
  use <- bool.guard(limit <= 0, Ok([]))
  let query = [
    #("channel", room),
    #("ts", root),
    #("latest", latest),
    #("inclusive", "true"),
    #("limit", "200"),
  ]
  let decoder = {
    use first <- decode.then(message.micros(root))
    use last <- decode.then(message.micros(latest))
    page("messages", entry(room, root, first, last, make))
  }
  thread_pages(
    api,
    token,
    query,
    decoder,
    "",
    None,
    ReplyWindow([], [], limit - 1),
  )
}

type Entry(a) {
  InThread(post: a, root: Bool, last: Bool)
  AfterMention
}

fn entry(
  room: String,
  root: String,
  first: Int,
  last: Int,
  make: Build(a),
) -> Decoder(Entry(a)) {
  use ts <- decode.field("ts", decode.string)
  use created <- decode.then(message.micros(ts))
  case created > last {
    True -> decode.success(AfterMention)
    False -> {
      let is_root = created == first
      let parent = case is_root {
        True -> ""
        False -> message.id(room, root)
      }
      use post <- decode.map(post(
        message.id(room, ts),
        parent,
        created / 1000,
        make,
      ))
      InThread(post, is_root, created == last)
    }
  }
}

fn post(
  id: String,
  parent: String,
  created: Int,
  make: Build(a),
) -> Decoder(a) {
  use user <- decode.optional_field("user", "", decode.string)
  use written <- decode.optional_field("text", "", decode.string)
  use human <- decode.then(message.human())
  use edited <- decode.then(
    decode.optionally_at(["edited", "ts"], 0, {
      use changed <- decode.then(decode.string)
      message.millis(changed)
    }),
  )
  decode.success(make(
    id,
    parent,
    user,
    text.plain(written),
    !human || user == "",
    created,
    edited,
    0,
  ))
}

fn page(field: String, one: Decoder(a)) -> Decoder(#(List(a), String)) {
  use items <- decode.field(field, decode.list(one))
  use next <- decode.then(decode.optionally_at(
    ["response_metadata", "next_cursor"],
    "",
    decode.string,
  ))
  decode.success(#(items, next))
}

fn cursor(
  query: List(#(String, String)),
  after: String,
) -> List(#(String, String)) {
  case after {
    "" -> query
    _ -> [#("cursor", after), ..query]
  }
}

fn channel_pages(
  api: String,
  token: String,
  query: List(#(String, String)),
  decoder: Decoder(#(List(a), String)),
  after: String,
  kept: List(a),
) -> Result(List(a), rest.Failure) {
  use #(items, next) <- result.try(web.read(
    api,
    token,
    "users.conversations",
    cursor(query, after),
    decoder,
  ))
  let kept = list.fold(items, kept, list.prepend)
  case next {
    "" -> Ok(list.reverse(kept))
    _ -> channel_pages(api, token, query, decoder, next, kept)
  }
}

fn thread_pages(
  api: String,
  token: String,
  query: List(#(String, String)),
  decoder: Decoder(#(List(Entry(a)), String)),
  after: String,
  root: Option(a),
  replies: ReplyWindow(a),
) -> Result(List(a), rest.Failure) {
  use #(items, next) <- result.try(web.read(
    api,
    token,
    "conversations.replies",
    cursor(query, after),
    decoder,
  ))
  let #(root, replies, done) = collect(items, root, replies)
  case done || next == "" {
    True -> {
      let replies = list.append(replies.oldest, list.reverse(replies.newest))
      Ok(case root {
        Some(post) -> [post, ..replies]
        None -> replies
      })
    }
    False -> thread_pages(api, token, query, decoder, next, root, replies)
  }
}

fn collect(
  entries: List(Entry(a)),
  root: Option(a),
  replies: ReplyWindow(a),
) -> #(Option(a), ReplyWindow(a), Bool) {
  case entries {
    [] -> #(root, replies, False)
    [AfterMention, ..] -> #(root, replies, True)
    [InThread(post, is_root, last), ..rest] -> {
      let #(root, replies) = case is_root {
        True -> #(Some(post), replies)
        False -> #(root, keep(replies, post))
      }
      case last {
        True -> #(root, replies, True)
        False -> collect(rest, root, replies)
      }
    }
  }
}

/// A capped queue, with the front in order and the back reversed.
type ReplyWindow(a) {
  ReplyWindow(oldest: List(a), newest: List(a), left: Int)
}

fn keep(window: ReplyWindow(a), post: a) -> ReplyWindow(a) {
  case window {
    ReplyWindow(oldest, newest, left) if left > 0 ->
      ReplyWindow(oldest, [post, ..newest], left - 1)
    ReplyWindow([_, ..oldest], newest, _) ->
      ReplyWindow(oldest, [post, ..newest], 0)
    ReplyWindow([], [], _) -> window
    ReplyWindow([], newest, _) ->
      keep(ReplyWindow(list.reverse(newest), [], 0), post)
  }
}

/// Match native user mentions before converting Slack's angle-bracket syntax.
pub fn request(text: String, bot: String) -> Option(String) {
  let mention = "<@" <> bot <> ">"
  case bot != "" && string.contains(text, mention) {
    True ->
      Some(text |> string.replace(mention, "") |> text.plain |> string.trim)
    False -> None
  }
}

/// Recover Slack's exact timestamp (including trailing zeroes) from a post id.
pub fn latest(id: String) -> String {
  case string.split_once(id, "-") {
    Ok(#(_, timestamp)) -> string.replace(timestamp, "_", ".")
    Error(Nil) -> ""
  }
}
