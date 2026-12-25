//// What the REST API of Mattermost lists. The public module names the types,
//// so it gives their constructors.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/result
import mattermost/rest

/// Asks who the bot is.
pub fn me(base: String, token: String) -> fn() -> Result(String, rest.Failure) {
  fn() {
    rest.read(base <> "/users/me", token, decode.at(["id"], decode.string))
  }
}

/// Lists the channels of the bot.
pub fn all(
  base: String,
  token: String,
  channel: fn(String, String, String, Int) -> c,
) -> fn() -> Result(List(c), rest.Failure) {
  fn() { rest.read(base <> "/users/me/channels", token, channels(channel)) }
}

/// Reads the posts of a channel changed since a time in milliseconds.
pub fn since(
  base: String,
  token: String,
  post: fn(String, String, String, String, Int, Int, List(f)) -> p,
  file: fn(String, String, Int) -> f,
) -> fn(String, Int) -> Result(List(p), rest.Failure) {
  fn(channel_id, since_ms) {
    // The id goes into the address.
    use id <- result.try(rest.identifier(channel_id))
    let path = "/channels/" <> id <> "/posts?since=" <> int.to_string(since_ms)
    rest.read(base <> path, token, posts(post, file))
  }
}

pub fn channels(
  channel: fn(String, String, String, Int) -> channel,
) -> Decoder(List(channel)) {
  decode.list({
    use id <- decode.field("id", decode.string)
    use kind <- decode.field("type", decode.string)
    use name <- decode.field("name", decode.string)
    use last_post_at <- decode.field("last_post_at", decode.int)
    decode.success(channel(id, kind, name, last_post_at))
  })
}

pub fn posts(
  post: fn(String, String, String, String, Int, Int, List(file)) -> post,
  file: fn(String, String, Int) -> file,
) -> Decoder(List(post)) {
  let one = {
    use id <- decode.field("id", decode.string)
    use user_id <- decode.field("user_id", decode.string)
    use message <- decode.field("message", decode.string)
    use kind <- decode.field("type", decode.string)
    use create_at <- decode.field("create_at", decode.int)
    use delete_at <- decode.field("delete_at", decode.int)
    use files <- decode.then(files_of(file))
    decode.success(post(id, user_id, message, kind, create_at, delete_at, files))
  }
  // `posts` also holds the older roots of threads; `order` names the answer.
  use order <- decode.field("order", decode.list(decode.string))
  use posts <- decode.field("posts", decode.dict(decode.string, one))
  decode.success(list.filter_map(order, dict.get(posts, _)))
}

/// A post without files has none of these fields, or null in them.
fn files_of(file: fn(String, String, Int) -> file) -> Decoder(List(file)) {
  decode.optionally_at(
    ["metadata", "files"],
    None,
    decode.optional(decode.list(one_file(file))),
  )
  |> decode.map(option.unwrap(_, []))
}

pub fn one_file(file: fn(String, String, Int) -> file) -> Decoder(file) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use bytes <- decode.field("size", decode.int)
  decode.success(file(id, name, bytes))
}
