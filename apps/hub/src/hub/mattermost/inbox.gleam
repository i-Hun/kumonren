//// The posts that people send to the bot. Only direct channels of the bot and
//// one other account are read or written. A post that could not be handled now
//// stops its channel, so that the order stays.

import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/access_record
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/confirm
import hub/mattermost/hold
import hub/mattermost/log
import hub/mattermost/question
import hub/record
import mattermost.{type Channel, type Post}
import sessions

/// A post may be stored a little after a later one.
pub const overlap_ms = 1000

/// One pass over all direct channels. A channel that fails holds up no other.
pub fn read(context: Context, bot: Mattermost) -> Nil {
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
        Some(_) -> links_first(posts)
        None -> posts
      }
      use _ <- result.try(
        list.try_each(ordered, handle(context, bot, channel, _)),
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

/// Whose account is linked to a person who can never sign in must be able to
/// link it anew, so a link does not wait behind the posts that wait for that.
fn links_first(posts: List(Post)) -> List(Post) {
  let #(links, others) =
    list.partition(posts, fn(post) {
      case mattermost.command(post.message) {
        mattermost.Link(_) -> True
        mattermost.Approve(_)
        | mattermost.Deny(_)
        | mattermost.Stop
        | mattermost.Message -> False
      }
    })
  list.append(links, others)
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
  let command = mattermost.command(post.message)
  case command {
    mattermost.Link(code) -> link(context, bot, channel.id, post, code)
    mattermost.Approve(_)
    | mattermost.Deny(_)
    | mattermost.Stop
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
            "This account is not linked to Kumoren. Open the page"
              <> " /app/mattermost of Kumoren, get a link code and send it here"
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
      keep(context, bot, audit.Anonymous, ".link", audit.Denied)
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
  person: String,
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
      turn_away(context, bot, channel.id, post, audit.Person(person), reply)
    hold.Start -> start(context, bot, channel, post, person, command)
  }
}

/// A post of a person who may start.
fn start(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
  person: String,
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
        mattermost.Stop -> stop(context, bot, channel, post, person)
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
  person: String,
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

/// The conversation of the person that the chat opens.
fn conversation(
  context: Context,
  bot: Mattermost,
  person: String,
) -> Result(String, log.Postponed) {
  let name = mattermost.conversation(bot.api.surface)
  let found = access.conversation(context, person, name)
  // A permission that cannot be recorded is not given: the post is retried.
  use _ <- result.try(
    access_record.conversation(context, person, found)
    |> log.failed("the access to the conversation"),
  )
  found |> log.failed("the conversation")
}

/// Stops what runs in the conversation of the chat, as the button of the web.
fn stop(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
) -> Result(Nil, log.Postponed) {
  use session_id <- result.try(conversation(context, bot, person))
  use entries <- result.try(
    case sessions.read_session(context.turns, session_id:) {
      // Nothing was ever written there.
      Error(sessions.UnknownSession) -> Ok([])
      found -> log.failed(found, "a session")
    },
  )
  let running =
    list.filter_map(entries, fn(entry) {
      case entry.turn {
        Some(sessions.Turn(turn_id:, state: sessions.Running))
        | Some(sessions.Turn(turn_id:, state: sessions.Waiting))
        | Some(sessions.Turn(turn_id:, state: sessions.Stopping)) -> Ok(turn_id)
        _ -> Error(Nil)
      }
    })
  use _ <- result.try(
    list.try_each(running, fn(turn_id) {
      case sessions.stop_turn(context.turns, session_id:, turn_id:) {
        // It ended meanwhile.
        Ok(_) | Error(sessions.TurnFinished) -> Ok(Nil)
        Error(refusal) -> log.failed(Error(refusal), "a stop")
      }
    }),
  )
  settle(bot, channel, post, case running {
    [] -> "Nothing is running."
    _ -> "Stopping."
  })
}

/// The same call as the web. The key makes a second delivery of the post, also
/// after a crash before it was stored, the same message.
fn message(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
) -> Result(Nil, log.Postponed) {
  use session_id <- result.try(conversation(context, bot, person))
  use received <- result.try(attachments.receive(
    context,
    bot,
    post,
    session_id,
    person,
  ))
  case received {
    attachments.Received(text:) ->
      accept(context, bot, channel, post, person, session_id, text)
    attachments.Refused(reason:) ->
      settle(bot, channel, post, "Not accepted: " <> reason)
  }
}

fn accept(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: String,
  session_id: String,
  text: String,
) -> Result(Nil, log.Postponed) {
  case context.accept_message(session_id, "mm-" <> post.id, text, person) {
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
    Error(refusal) -> {
      let refused = fn(reason) {
        settle(bot, channel, post, "Not accepted: " <> reason)
      }
      case refusal {
        sessions.EmptyText -> refused("the message has no text.")
        sessions.TextTooLong(..) -> refused("the message is too long.")
        sessions.NullCharacter -> refused("a null character.")
        sessions.RequestKeyReused -> refused("this post was already received.")
        sessions.InvalidSessionId
        | sessions.InvalidRequestKey
        | sessions.InvalidTurnId
        | sessions.InvalidClaimKey
        | sessions.InvalidCode
        | sessions.InvalidSandboxName
        | sessions.InvalidClaimNumber
        | sessions.InvalidLease
        | sessions.InvalidSequence
        | sessions.EmptyAnswer
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.ClaimLost
        | sessions.TurnFinished
        | sessions.TurnStopped
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.TryAgain
        | sessions.StoreDefect(_) -> log.failed(Error(refusal), "a message")
      }
    }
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
