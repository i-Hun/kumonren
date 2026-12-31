//// Shared mentions delivered by Slack and Telegram, and recent Telegram posts.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost/delivered.{type Attached, Attached}
import mattermost/ports.{type Failure}
import mattermost/postgres as shared
import mattermost/push/sql
import mattermost/rooms/postgres as rooms
import pog
import storage

pub type Pending {
  Pending(
    id: String,
    room: String,
    root: String,
    topic: String,
    reply: String,
    sender: String,
    text: String,
    written_ms: Int,
    telegram: Bool,
    files: List(Attached),
  )
}

pub type TelegramPost {
  TelegramPost(
    id: String,
    parent: String,
    sender: String,
    author: String,
    text: String,
    written_ms: Int,
    request: Option(String),
  )
}

/// See a group without allowing it or marking any other group as absent.
pub fn see_group(
  database: pog.Connection,
  id: String,
  title: String,
  private: Bool,
) -> Result(Nil, Failure) {
  shared.query(storage.write(database, sql.see_group(_, id, title, private)))
  |> result.replace(Nil)
}

pub const leave_group = rooms.leave

/// `None` while the channel is not read, else whether its files are.
pub fn is_open(
  database: pog.Connection,
  id: String,
) -> Result(Option(Bool), Failure) {
  use found <- result.map(shared.query(sql.is_open(database, id)))
  list.first(found.rows)
  |> option.from_result
  |> option.map(fn(row) { row.files })
}

/// Slack has already normalized the request id; keep the raw mention.
pub fn slack(
  database: pog.Connection,
  room: String,
  root: String,
  id: String,
  sender: String,
  text: String,
  written_ms: Int,
  files: List(Attached),
) -> Result(Nil, Failure) {
  use tx, _ <- while_open(database, room, written_ms)
  keep_mention(
    tx,
    Pending(id, room, root, "", root, sender, text, written_ms, False, files),
    "",
  )
}

pub fn edit_slack(
  database: pog.Connection,
  id: String,
  text: String,
) -> Result(Nil, Failure) {
  shared.query(storage.write(database, sql.edit_slack(_, id, text)))
  |> result.replace(Nil)
}

pub fn drop_slack(
  database: pog.Connection,
  id: String,
) -> Result(Nil, Failure) {
  shared.query(storage.write(database, sql.drop_slack(_, id)))
  |> result.replace(Nil)
}

pub fn edit_telegram(
  database: pog.Connection,
  room: String,
  post: TelegramPost,
) -> Result(Nil, Failure) {
  use tx, _ <- while_open(database, room, post.written_ms)
  shared.query(sql.edit_telegram(
    tx,
    room,
    post.id,
    post.sender,
    post.text,
    option.unwrap(post.request, ""),
    option.is_some(post.request),
  ))
  |> result.replace(Nil)
}

pub fn telegram_reply(
  database: pog.Connection,
  room: String,
  topic: String,
  root: String,
  requested_ms: Int,
  post: TelegramPost,
) -> Result(Nil, Failure) {
  use tx, since_ms <- while_open(database, room, requested_ms)
  use found <- result.try(
    shared.query(sql.keep_reply(
      tx,
      room,
      topic,
      root,
      post.id,
      post.parent,
      post.sender,
      post.author,
      post.text,
      post.written_ms,
      since_ms,
    )),
  )
  case found.rows {
    [row] if row.kept ->
      shared.query(sql.trim_thread(tx, room, topic, root))
      |> result.replace(Nil)
    _ -> Ok(Nil)
  }
}

/// The embedded parent provides context only: it never opens its own request.
pub fn telegram(
  database: pog.Connection,
  room: String,
  topic: String,
  post: TelegramPost,
  parent: Option(TelegramPost),
  files: List(Attached),
) -> Result(Nil, Failure) {
  use tx, since_ms <- while_open(database, room, post.written_ms)
  use _ <- result.try(case parent {
    Some(parent) if parent.id == post.parent && parent.written_ms >= since_ms ->
      keep_recent(tx, room, topic, parent, since_ms) |> result.replace(Nil)
    _ -> Ok(Nil)
  })
  use root <- result.try(keep_recent(tx, room, topic, post, since_ms))
  case post.request {
    None -> Ok(Nil)
    Some(text) ->
      keep_mention(
        tx,
        Pending(
          id: room <> "-" <> post.id,
          room:,
          root:,
          topic:,
          reply: post.id,
          sender: post.sender,
          text:,
          written_ms: post.written_ms,
          telegram: True,
          files:,
        ),
        post.parent,
      )
  }
}

fn while_open(
  database: pog.Connection,
  room: String,
  written_ms: Int,
  work: fn(pog.Connection, Int) -> Result(Nil, Failure),
) -> Result(Nil, Failure) {
  use tx <- storage.transaction(database, shared.failure)
  use open <- result.try(shared.query(sql.lock_open(tx, room, written_ms)))
  case open.rows {
    [] -> Ok(Nil)
    [row, ..] -> work(tx, row.since_ms)
  }
}

fn keep_mention(
  tx: pog.Connection,
  mention: Pending,
  parent: String,
) -> Result(Nil, Failure) {
  shared.query(sql.keep_mention(
    tx,
    mention.id,
    mention.room,
    mention.root,
    mention.topic,
    mention.reply,
    parent,
    mention.sender,
    mention.text,
    mention.written_ms,
    mention.telegram,
    json.array(mention.files, fn(file) {
      json.object([
        #("id", json.string(file.id)),
        #("name", json.string(file.name)),
        #("bytes", json.int(file.bytes)),
      ])
    })
      |> json.to_string,
  ))
  |> result.replace(Nil)
}

fn keep_recent(
  tx: pog.Connection,
  room: String,
  topic: String,
  post: TelegramPost,
  since_ms: Int,
) -> Result(String, Failure) {
  use found <- result.try(
    shared.query(sql.keep_recent(
      tx,
      room,
      topic,
      post.id,
      post.parent,
      post.sender,
      post.author,
      post.text,
      post.written_ms,
      since_ms,
    )),
  )
  use row <- result.try(
    list.first(found.rows)
    |> result.replace_error(ports.Defect("no Telegram root")),
  )
  use <- bool.guard(!row.kept, Ok(row.root_id))
  shared.query(sql.trim_thread(tx, room, topic, row.root_id))
  |> result.replace(row.root_id)
}

pub fn pending(database: pog.Connection) -> Result(List(Pending), Failure) {
  use found <- result.try(shared.query(sql.pending(database)))
  use row <- list.try_map(found.rows)
  let file = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use bytes <- decode.field("bytes", decode.int)
    decode.success(Attached(id:, name:, bytes:))
  }
  use files <- result.map(
    json.parse(row.files, decode.list(file))
    |> result.replace_error(ports.Defect("the files of a mention")),
  )
  Pending(
    row.request_id,
    row.room_id,
    row.root_id,
    row.topic_id,
    row.reply_id,
    row.sender_id,
    row.body,
    row.written_ms,
    row.telegram,
    files,
  )
}

pub fn done(database: pog.Connection, id: String) -> Result(Nil, Failure) {
  shared.query(storage.write(database, sql.done(_, id))) |> result.replace(Nil)
}

pub fn context(
  database: pog.Connection,
  pending: Pending,
) -> Result(List(TelegramPost), Failure) {
  use found <- result.map(shared.query(sql.context(database, pending.id)))
  use row <- list.map(found.rows)
  TelegramPost(
    row.id,
    row.parent,
    row.sender_id,
    row.author,
    row.body,
    row.written_ms,
    None,
  )
}

pub fn prune(database: pog.Connection) -> Result(Nil, Failure) {
  shared.query(storage.write(database, sql.prune)) |> result.replace(Nil)
}
