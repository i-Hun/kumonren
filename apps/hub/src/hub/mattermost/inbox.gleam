//// The posts that people send to the bot. Only direct channels of the bot and
//// one other account are read or written. A post that could not be handled now
//// stops its channel, so that the order stays.

import audit
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/access_record
import hub/context.{type Context, type Mattermost}
import hub/mattermost/confirm
import hub/mattermost/log
import hub/record
import mattermost.{type Channel, type Post}
import sessions

const conversation = "mattermost"

/// A post may be stored a little after a later one.
pub const overlap_ms = 1000

pub fn read(context: Context, bot: Mattermost) -> Nil {
  let found = {
    use floor <- result.try(
      mattermost.serving(bot.store) |> log.failed("the floor"),
    )
    use id <- result.try(bot.api.me() |> log.failed("who the bot is"))
    use channels <- result.map(bot.api.channels() |> log.failed("the channels"))
    use channel <- list.each(channels)
    case channel.kind, mattermost.partner(channel.name, bot: id) {
      "D", Ok(account) -> {
        let _ = read_channel(context, bot, channel, account, floor - overlap_ms)
        Nil
      }
      _, _ -> Nil
    }
  }
  result.unwrap(found, Nil)
}

fn read_channel(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  account: String,
  oldest: Int,
) -> Result(Nil, Nil) {
  use cursor <- result.try(
    mattermost.cursor(bot.store, channel.id) |> log.failed("the cursor"),
  )
  case channel.last_post_at > cursor {
    False -> Ok(Nil)
    True -> {
      use posts <- result.try(
        bot.api.posts(channel.id, int.max(0, cursor - overlap_ms))
        |> log.failed("the posts"),
      )
      let posts =
        posts
        |> list.filter(fn(post) {
          post.user_id == account
          && post.kind == ""
          && post.delete_at == 0
          // Mattermost also lists an old post that was edited.
          && post.create_at >= oldest
        })
        |> list.sort(fn(a, b) { int.compare(a.create_at, b.create_at) })
      use _ <- result.try(
        list.try_each(posts, handle(context, bot, channel.id, _)),
      )
      let read =
        list.fold(posts, channel.last_post_at, fn(latest, post) {
          int.max(latest, post.create_at)
        })
      mattermost.move_cursor(bot.store, channel.id, read)
      |> log.failed("the cursor")
    }
  }
}

fn handle(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
) -> Result(Nil, Nil) {
  use before <- result.try(
    mattermost.is_handled(bot.store, post.id) |> log.failed("a post"),
  )
  case before, mattermost.command(post.message) {
    True, _ -> Ok(Nil)
    False, mattermost.Link(code) -> link(context, bot, channel, post, code)
    False, command -> {
      use person <- result.try(
        mattermost.person_of(bot.store, post.user_id)
        |> log.failed("the link of an account"),
      )
      case person {
        None ->
          turn_away(
            context,
            bot,
            channel,
            post,
            audit.Anonymous,
            "This account is not linked to Kumoren. Open the Mattermost page"
              <> " (/mattermost) of Kumoren, get a link code and send it here"
              <> " as `link <code>`.",
          )
        Some(person) ->
          from_person(context, bot, channel, post, person, command)
      }
    }
  }
}

fn link(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  code: String,
) -> Result(Nil, Nil) {
  use person <- result.try(
    mattermost.link(bot.store, code, post.user_id) |> log.failed("a link"),
  )
  case person {
    Some(person) -> {
      // Before the post is stored: the link exists even if that fails.
      keep(context, audit.Person(person), "mattermost.link", audit.Done)
      settle(
        bot,
        channel,
        post,
        "This account is linked. Write a message to start.",
      )
    }
    None -> {
      use _ <- result.map(settle(
        bot,
        channel,
        post,
        "This code is wrong or expired. Get a new one on the web page.",
      ))
      keep(context, audit.Anonymous, "mattermost.link", audit.Denied)
    }
  }
}

/// A post that is refused. It is recorded after it is stored, so once.
fn turn_away(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  actor: audit.Actor,
  reply: String,
) -> Result(Nil, Nil) {
  use _ <- result.map(settle(bot, channel, post, reply))
  keep(context, actor, "mattermost.post", audit.Denied)
}

fn keep(
  context: Context,
  actor: audit.Actor,
  name: String,
  outcome: audit.Outcome,
) -> Nil {
  record.keep(context, record.action(actor, None, name, conversation, outcome))
}

fn from_person(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
  command: mattermost.Command,
) -> Result(Nil, Nil) {
  use active <- result.try(
    context.is_active(person) |> log.failed("whether a person is active"),
  )
  case active, command {
    False, _ ->
      turn_away(
        context,
        bot,
        channel,
        post,
        audit.Person(person),
        "Your access to Kumoren is closed.",
      )
    True, mattermost.Approve(code) ->
      confirmation(context, bot, channel, post, person, confirm.Approve, code)
    True, mattermost.Deny(code) ->
      confirmation(context, bot, channel, post, person, confirm.Deny, code)
    True, _ -> message(context, bot, channel, post, person)
  }
}

fn confirmation(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
  choice: confirm.Choice,
  code: String,
) -> Result(Nil, Nil) {
  use said <- result.try(confirm.answer(
    context,
    bot,
    channel,
    post.user_id,
    person,
    choice,
    code,
  ))
  settle(bot, channel, post, said)
}

/// The same call as the web. The key makes a second delivery of the post, also
/// after a crash before it was stored, the same message.
fn message(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
) -> Result(Nil, Nil) {
  let found = access.conversation(context, person, conversation)
  // A permission that cannot be recorded is not given: the post is retried.
  use _ <- result.try(
    access_record.conversation(context, person, found)
    |> log.failed("the access to the conversation"),
  )
  use session_id <- result.try(found |> log.failed("the conversation"))
  let accepted =
    context.accept_message(session_id, "mm-" <> post.id, post.message, person)
  case accepted {
    Ok(receipt) ->
      mattermost.accepted(
        bot.store,
        post.id,
        channel,
        post.user_id,
        person,
        session_id,
        receipt.sequence,
      )
      |> log.failed("a message")
    Error(sessions.EmptyText) ->
      settle(bot, channel, post, "Not accepted: the message has no text.")
    Error(sessions.TextTooLong(..)) ->
      settle(bot, channel, post, "Not accepted: the message is too long.")
    Error(sessions.NullCharacter) ->
      settle(bot, channel, post, "Not accepted: a null character.")
    Error(sessions.RequestKeyReused) ->
      settle(
        bot,
        channel,
        post,
        "Not accepted: this post was already received.",
      )
    Error(refusal) -> log.failed(Error(refusal), "a message")
  }
}

/// A post without a result to wait for. It is stored before the reply, so what
/// it did is never done twice; a reply that fails is lost.
fn settle(
  bot: Mattermost,
  channel: String,
  post: Post,
  reply: String,
) -> Result(Nil, Nil) {
  use _ <- result.map(
    mattermost.handled(bot.store, post.id, channel, post.user_id)
    |> log.failed("a post"),
  )
  let _ = bot.api.send(channel, reply) |> log.failed("a reply")
  Nil
}
