//// The poller's intake of the shared messages Slack and Telegram delivered.
//// They stay in the database until the common intake has handled them.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/shared_input
import hub/mattermost/shared_intake.{Mention}
import mattermost
import mattermost_rooms.{type Pending, type Push, Post} as rooms

pub fn read(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
) -> Nil {
  case source(context, bot) {
    None -> Nil
    Some(source) -> {
      let _ = drain(context, bot, source, still_mine)
      Nil
    }
  }
}

/// The shared chats that this bot delivers, if it does.
pub fn source(context: Context, bot: Mattermost) -> Option(Push) {
  list.find(context.pushed_rooms, fn(push) {
    case push {
      rooms.Slack(..) -> bot.api.surface == mattermost.on_slack
      rooms.Telegram -> bot.api.surface == mattermost.on_telegram
    }
  })
  |> option.from_result
}

fn drain(
  context: Context,
  bot: Mattermost,
  source: Push,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use pending <- result.try(
    rooms.pending(context.database) |> log.failed("the shared mentions"),
  )
  let telegram = source == rooms.Telegram
  let pending = list.filter(pending, fn(post) { post.telegram == telegram })
  use <- bool.guard(pending == [], Ok(Nil))
  use bot_id <- result.map(case source {
    rooms.Telegram -> Ok("")
    rooms.Slack(api:, token:) ->
      rooms.slack_bot(api, token)
      |> result.map_error(mattermost.api_failure_to_string)
      |> log.failed("who the Slack bot is")
  })
  list.each(pending, fn(post) {
    use <- bool.guard(!still_mine(), Nil)
    let _ = handle(context, bot, source, bot_id, post)
    Nil
  })
}

fn handle(
  context: Context,
  bot: Mattermost,
  source: Push,
  bot_id: String,
  post: Pending,
) -> Result(Nil, log.Postponed) {
  let request = case source {
    rooms.Telegram -> Some(post.text)
    rooms.Slack(..) if post.sender == bot_id -> None
    rooms.Slack(..) -> rooms.slack_request(post.text, bot_id)
  }
  let handled = case request {
    None -> Ok(Nil)
    Some(request) -> {
      let address = case source {
        rooms.Slack(..) -> rooms.address(post.room, post.root)
        rooms.Telegram -> rooms.telegram_address(post)
      }
      shared_intake.handle(
        context,
        bot,
        Mention(
          room: post.room,
          root: post.root,
          address:,
          id: post.id,
          sender: post.sender,
          written_ms: post.written_ms,
          request:,
          human: fn() { Ok(True) },
          files: fn() { Ok(rooms.pushed_files(post)) },
          input: fn(files) { input(context, source, post, request, files) },
        ),
      )
    }
  }
  use Nil <- result.try(case handled {
    Error(log.StepFailed(retry: False, ..)) ->
      mattermost.handled(bot.store, post.id, post.room, post.sender)
      |> log.failed("a discarded mention")
    Ok(Nil) -> Ok(Nil)
    Error(log.StepFailed(retry: True, ..) as failure)
    | Error(log.NoAnswer as failure)
    | Error(log.Waiting as failure)
    | Error(log.NotTaken(..) as failure)
    | Error(log.Elsewhere as failure) -> Error(failure)
  })
  rooms.handled(context.database, post.id) |> log.failed("a shared mention")
}

fn input(
  context: Context,
  source: Push,
  post: Pending,
  request: String,
  files: List(String),
) -> Result(String, log.Postponed) {
  case source {
    rooms.Telegram -> {
      use posts <- result.try(
        rooms.telegram_thread(context.database, post)
        |> log.failed("a Telegram thread"),
      )
      let mention =
        Post(
          post.reply,
          post.root,
          post.sender,
          post.text,
          False,
          post.written_ms,
          0,
          0,
          False,
        )
      let posts = list.reverse(posts)
      shared_input.text(posts, post.root, mention, request, files, Ok)
    }
    rooms.Slack(api:, token:) ->
      case rooms.slack_thread(api, token, post) {
        Ok(posts) -> shared_input.slack_text(posts, post.id, request, files)
        Error(failure) ->
          case rooms.slack_thread_gone(failure) {
            True -> log.discard("a Slack thread")
            False ->
              Error(mattermost.api_failure_to_string(failure))
              |> log.failed("a Slack thread")
          }
      }
  }
}
