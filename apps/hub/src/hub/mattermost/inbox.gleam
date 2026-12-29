//// Direct messages to the bot, handled in order within each channel.

import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/commands
import hub/mattermost/confirm
import hub/mattermost/conversation
import hub/mattermost/hold
import hub/mattermost/log
import hub/mattermost/message
import hub/mattermost/question
import hub/mattermost/recipient.{type Recipient}
import hub/record
import mattermost.{type Channel, type Post}
import people

/// A post may be stored a little after a later one.
pub const overlap_ms = 1000

/// One pass over all direct channels. A channel that fails holds up no other.
/// It ends when the pass is no longer `still_mine`.
pub fn read(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
) -> Nil {
  let found = {
    use floor <- result.try(
      mattermost.floor(bot.store) |> log.failed("the floor"),
    )
    use id <- result.try(
      bot.api.me()
      |> result.map_error(mattermost.api_failure_to_string)
      |> log.failed("who the bot is"),
    )
    use channels <- result.map(
      bot.api.channels()
      |> result.map_error(mattermost.api_failure_to_string)
      |> log.failed("the channels"),
    )
    use channel <- list.each(channels)
    case channel.kind, mattermost.partner(channel.name, bot: id) {
      "D", Ok(account) -> {
        let oldest = floor - overlap_ms
        let _ = read_channel(context, bot, channel, account, oldest, still_mine)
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
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use cursor <- result.try(
    mattermost.cursor(bot.store, channel.id) |> log.failed("the cursor"),
  )
  case channel.last_post_at > cursor {
    False -> Ok(Nil)
    True -> {
      use held <- result.try(hold.read(bot, channel.id))
      use <- bool.guard(
        hold.is_quiet(context, bot, channel, account, held),
        Ok(Nil),
      )
      use posts <- result.try(
        bot.api.posts(channel.id, int.max(0, cursor - overlap_ms))
        |> result.map_error(mattermost.api_failure_to_string)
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
      let ordered = case held {
        Some(_) -> hold.links_first(posts)
        None -> posts
      }
      use _ <- result.try(
        list.try_each(ordered, fn(post) {
          use <- bool.guard(!still_mine(), Error(log.Waiting))
          handle(context, bot, channel, post)
        }),
      )
      let read =
        list.fold(posts, channel.last_post_at, fn(latest, post) {
          int.max(latest, post.create_at)
        })
      use _ <- result.map(
        mattermost.move_cursor(bot.store, channel.id, read)
        |> log.failed("the cursor"),
      )
      bool.guard(held == None, Nil, fn() { hold.release(bot, channel.id) })
    }
  }
}

fn handle(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
) -> Result(Nil, log.Postponed) {
  use before <- result.try(
    mattermost.is_handled(bot.store, post.id) |> log.failed("a post"),
  )
  use <- bool.guard(before, Ok(Nil))
  // With a file a word is a caption: the file must reach the agent.
  let command = mattermost.command(post.message)
  let command = case command, post.files {
    mattermost.Word(_), [_, ..] -> mattermost.Message
    mattermost.Word(_), []
    | mattermost.Link(_), _
    | mattermost.Approve(_), _
    | mattermost.Deny(_), _
    | mattermost.Stop, _
    | mattermost.Start, _
    | mattermost.Message, _
    -> command
  }
  case command {
    mattermost.Link(code) -> link(context, bot, channel.id, post, code)
    mattermost.Approve(_)
    | mattermost.Deny(_)
    | mattermost.Stop
    | mattermost.Word(_)
    | mattermost.Start
    | mattermost.Message -> {
      use person <- result.try(
        mattermost.person_of(bot.store, post.user_id)
        |> log.failed("the link of an account"),
      )
      case person {
        None ->
          turn_away(
            context,
            bot,
            channel.id,
            post,
            audit.Anonymous,
            "This account is not linked to Kumonren. Open the page"
              <> " /app/mattermost of Kumonren, get a link code and send it here"
              <> " as `link <code>`.",
          )
        Some(person) ->
          from_person(
            context,
            bot,
            channel,
            post,
            recipient.of(context.database, person),
            command,
          )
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
) -> Result(Nil, log.Postponed) {
  use person <- result.try(
    mattermost.link(bot.store, code, post.user_id) |> log.failed("a link"),
  )
  case person {
    Some(person) -> {
      // Before the post is stored: the link exists even if that fails.
      keep(context, bot, audit.Person(person), ".link", audit.Done)
      // What the bot said was for the person of the old link.
      hold.release(bot, channel)
      settle(bot, channel, post, linked(recipient.of(context.database, person)))
    }
    None -> {
      // An expired code gives no identity. Only an existing link can supply it.
      use current <- result.try(
        mattermost.person_of(bot.store, post.user_id)
        |> log.failed("the link of an account"),
      )
      let language = case current {
        Some(id) -> recipient.of(context.database, id).language
        None -> people.English
      }
      use _ <- result.map(settle(
        bot,
        channel,
        post,
        recipient.say(
          language,
          "This code is wrong or expired. Get a new one on the web page.",
          "Код неверный или срок его действия истёк. Получите новый код на сайте.",
        ),
      ))
      keep(context, bot, audit.Anonymous, ".link", audit.Denied)
    }
  }
}

fn linked(person: Recipient) -> String {
  recipient.say(
    person.language,
    "This account is linked. Write a message to start.",
    "Аккаунт привязан. Напишите сообщение, чтобы начать.",
  )
}

/// A post that is refused. It is recorded after it is stored, so once.
fn turn_away(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  actor: audit.Actor,
  reply: String,
) -> Result(Nil, log.Postponed) {
  use _ <- result.map(settle(bot, channel, post, reply))
  keep(context, bot, actor, ".post", audit.Denied)
}

fn keep(
  context: Context,
  bot: Mattermost,
  actor: audit.Actor,
  what: String,
  outcome: audit.Outcome,
) -> Nil {
  let chat = mattermost.conversation(bot.api.surface)
  record.keep(context, record.action(actor, None, chat <> what, chat, outcome))
}

fn from_person(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
  person: Recipient,
  command: mattermost.Command,
) -> Result(Nil, log.Postponed) {
  use decision <- result.try(hold.decide(
    context,
    bot,
    channel,
    post,
    person,
    limit: hold.limit_seconds,
  ))
  case decision {
    hold.TurnAway(reply:) ->
      turn_away(context, bot, channel.id, post, audit.Person(person.id), reply)
    hold.Start -> start(context, bot, channel, post, person, command)
  }
}

/// A post of a person who may start.
fn start(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
  person: Recipient,
  command: mattermost.Command,
) -> Result(Nil, log.Postponed) {
  // First, because an option may look like a command.
  let channel = channel.id
  use said <- result.try(question.answer(context, bot, channel, person, post))
  case said {
    Some(said) -> settle(bot, channel, post, said)
    None ->
      case command {
        mattermost.Approve(code) ->
          confirmation(
            context,
            bot,
            channel,
            post,
            person,
            confirm.Approve,
            code,
          )
        mattermost.Deny(code) ->
          confirmation(context, bot, channel, post, person, confirm.Deny, code)
        mattermost.Stop -> {
          use said <- result.try(conversation.stop(context, bot, person))
          settle(bot, channel, post, said)
        }
        mattermost.Word(word) -> {
          use said <- result.try(commands.run(
            context,
            bot,
            channel,
            post,
            person,
            word,
          ))
          case said {
            Some(said) -> settle(bot, channel, post, said)
            None -> Ok(Nil)
          }
        }
        mattermost.Start -> settle(bot, channel, post, linked(person))
        mattermost.Link(_) | mattermost.Message ->
          message(context, bot, channel, post, person)
      }
  }
}

fn confirmation(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: Recipient,
  choice: confirm.Choice,
  code: String,
) -> Result(Nil, log.Postponed) {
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
  person: Recipient,
) -> Result(Nil, log.Postponed) {
  use session_id <- result.try(conversation.open(context, bot, person.id))
  use outcome <- result.try(message.accept(
    context,
    bot,
    post,
    session_id,
    person,
  ))
  case outcome {
    message.Accepted(sequence:) ->
      mattermost.accepted(
        bot.store,
        post.id,
        channel,
        post.user_id,
        person.id,
        session_id,
        sequence,
      )
      |> log.failed("a message")
    message.Refused(reason:) ->
      settle(bot, channel, post, message.not_accepted(person, reason))
  }
}

/// A post without a result to wait for. It is stored before the reply, so what
/// it did is never done twice; a reply that fails is lost.
fn settle(
  bot: Mattermost,
  channel: String,
  post: Post,
  reply: String,
) -> Result(Nil, log.Postponed) {
  use _ <- result.map(
    mattermost.handled(bot.store, post.id, channel, post.user_id)
    |> log.failed("a post"),
  )
  let _ =
    bot.api.send(channel, reply, [])
    |> result.map_error(mattermost.api_failure_to_string)
    |> log.failed("a reply")
  Nil
}
