//// Slice: a call of the Bot Connector. Its token is checked, and what a person
//// wrote is kept before the call is answered, so that nothing is lost. A
//// repeated call changes nothing.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost/delivered
import mattermost/ports.{type Failure}
import mattermost/rest
import mattermost/surface
import mattermost/teams/activity.{type Activity}
import mattermost/teams/postgres as addresses
import mattermost/teams/token.{type Token}
import mattermost/teams/web.{type Bot, type Hosts}
import pog

/// Why a call was not taken.
pub type Refused {
  /// No token of the Bot Connector for this application and this activity.
  NotSigned
  /// Signed with a key that does not stand for the channel of the activity.
  NotEndorsed
  Unreadable
  NoKeys(rest.Failure)
  NotKept(Failure)
}

/// The status to answer with, and a word for the body and the log.
pub fn answer(refused: Refused) -> #(Int, String) {
  case refused {
    NotSigned -> #(401, "not_signed")
    NotEndorsed -> #(403, "not_endorsed")
    Unreadable -> #(400, "unreadable")
    NoKeys(_) -> #(503, "no_keys")
    NotKept(_) -> #(503, "not_kept")
  }
}

/// `authorization` is the header of that name, `None` without one. `now` is in
/// milliseconds.
pub fn receive(
  database: pog.Connection,
  hosts: Hosts,
  bot: Bot,
  authorization: Option(String),
  body: BitArray,
  now: Int,
) -> Result(Nil, Refused) {
  // Before the body is read: without a token there is nothing to say.
  use token <- result.try(case authorization {
    Some(header) -> token.read(header) |> result.replace_error(NotSigned)
    None -> Error(NotSigned)
  })
  use found <- result.try(
    activity.read(body) |> result.replace_error(Unreadable),
  )
  use _ <- result.try(check(hosts, bot, token, found, now))
  keep(database, found, bot.tenant) |> result.map_error(NotKept)
}

fn check(
  hosts: Hosts,
  bot: Bot,
  token: Token,
  found: Activity,
  now: Int,
) -> Result(Nil, Refused) {
  let meant =
    token.meant_for(
      token.claims,
      app_id: bot.app_id,
      service_url: found.service_url,
      now_seconds: now / 1000,
    )
  // Cheap, and before anything is asked for over the network.
  use <- bool.guard(!meant, Error(NotSigned))
  use key <- result.try(key(hosts, token.key_id, now))
  use <- bool.guard(!token.signed_by(token, key), Error(NotSigned))
  case list.contains(key.endorsements, found.channel_id) {
    True -> Ok(Nil)
    False -> Error(NotEndorsed)
  }
}

/// The key of this name. An unknown one may be new.
fn key(hosts: Hosts, id: String, now: Int) -> Result(token.Key, Refused) {
  let look = fn(again) {
    use body <- result.try(
      web.keys(hosts, again:, now_ms: now) |> result.map_error(NoKeys),
    )
    use keys <- result.map(
      token.keys(body)
      |> result.map_error(fn(error) { NoKeys(rest.UnexpectedReply(error)) }),
    )
    list.find(keys, fn(key) { key.id == id })
  }
  use found <- result.try(look(False))
  case found {
    Ok(key) -> Ok(key)
    Error(Nil) -> {
      use again <- result.try(look(True))
      result.replace_error(again, NotSigned)
    }
  }
}

fn keep(
  database: pog.Connection,
  found: Activity,
  tenant: String,
) -> Result(Nil, Failure) {
  case activity.news(found, tenant:) {
    activity.Posted(
      post_id:,
      channel_id:,
      conversation:,
      user_id:,
      message:,
      files:,
    ) -> {
      let address = addresses.Address(conversation, found.service_url)
      use _ <- result.try(addresses.keep(database, channel_id, address))
      // Teams gives a file out only with a certificate of the application, so
      // only its name is kept, to say that it cannot be read.
      let files =
        list.index_map(files, fn(name, index) {
          delivered.Attached(activity.file_id(post_id, index), name, 0)
        })
      let kept =
        delivered.Kept(post_id:, channel_id:, user_id:, message:, files:)
      delivered.keep(database, surface.Teams, kept, settle_ms: 0)
    }
    activity.Edited(post_id:, message:) ->
      delivered.edit(database, surface.Teams, post_id, message)
    activity.Deleted(post_id:) ->
      delivered.drop(database, surface.Teams, post_id)
    activity.Nothing -> Ok(Nil)
  }
}
