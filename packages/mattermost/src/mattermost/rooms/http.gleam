//// What the REST API of Mattermost says of channels that a team shares: the
//// posts, one thread and who wrote. The public module names the types, so it
//// gives their constructors.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/result
import mattermost/listing
import mattermost/rest

/// Fields of a post: id, root, account, text, automated, created, edited and
/// deleted.
type Build(post) =
  fn(String, String, String, String, Bool, Int, Int, Int, Bool) -> post

pub fn me_name(base: String, token: String) -> Result(String, rest.Failure) {
  rest.read(base <> "/users/me", token, decode.at(["username"], decode.string))
}

pub fn account(
  base: String,
  token: String,
  user_id: String,
  build: fn(String, Bool) -> account,
) -> Result(account, rest.Failure) {
  use id <- result.try(rest.identifier(user_id))
  rest.read(base <> "/users/" <> id, token, {
    use name <- decode.field("username", decode.string)
    use bot <- decode.optional_field("is_bot", False, decode.bool)
    decode.success(build(name, bot))
  })
}

pub fn since(
  base: String,
  token: String,
  room_id: String,
  since_ms: Int,
  build: Build(post),
) -> Result(List(post), rest.Failure) {
  use id <- result.try(rest.identifier(room_id))
  let path = "/channels/" <> id <> "/posts?since=" <> int.to_string(since_ms)
  rest.read(base <> path, token, posts(build))
}

pub fn files(
  base: String,
  token: String,
  post_id: String,
  build: fn(String, String, Int) -> file,
) -> Result(List(file), rest.Failure) {
  use id <- result.try(rest.identifier(post_id))
  rest.read(
    base <> "/posts/" <> id <> "/files/info",
    token,
    decode.list(listing.one_file(build)),
  )
}

/// The newest `limit` posts of a thread, its root among them when it fits.
pub fn thread(
  base: String,
  token: String,
  root_id: String,
  limit: Int,
  build: Build(post),
) -> Result(List(post), rest.Failure) {
  use id <- result.try(rest.identifier(root_id))
  let path =
    "/posts/" <> id <> "/thread?direction=up&perPage=" <> int.to_string(limit)
  rest.read(base <> path, token, posts(build))
}

pub fn posts(build: Build(post)) -> Decoder(List(post)) {
  let one = {
    use id <- decode.field("id", decode.string)
    use root <- decode.optional_field("root_id", "", decode.string)
    use user <- decode.field("user_id", decode.string)
    use message <- decode.field("message", decode.string)
    use kind <- decode.field("type", decode.string)
    use create_at <- decode.field("create_at", decode.int)
    use edit_at <- decode.optional_field("edit_at", 0, decode.int)
    use delete_at <- decode.field("delete_at", decode.int)
    use from_bot <- decode.then(flag("from_bot"))
    use from_webhook <- decode.then(flag("from_webhook"))
    // Absent or `null` for a post without attachments.
    use file_ids <- decode.optional_field(
      "file_ids",
      [],
      decode.one_of(decode.list(decode.string), [decode.success([])]),
    )
    let automated = kind != "" || from_bot || from_webhook
    decode.success(build(
      id,
      root,
      user,
      message,
      automated,
      create_at,
      edit_at,
      delete_at,
      file_ids != [],
    ))
  }
  use order <- decode.field("order", decode.list(decode.string))
  use posts <- decode.field("posts", decode.dict(decode.string, one))
  decode.success(list.filter_map(order, dict.get(posts, _)))
}

/// Mattermost writes these as the word `"true"`.
fn flag(name: String) -> Decoder(Bool) {
  decode.optionally_at(["props", name], False, {
    use value <- decode.then(decode.string)
    decode.success(value == "true")
  })
}
