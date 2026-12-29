//// The commands of a conversation that a person sends to the bot as a word.

import gleam/option.{type Option, None, Some}
import gleam/result
import hub/chat_command
import hub/context.{type Context, type Mattermost}
import hub/mattermost/conversation
import hub/mattermost/log
import hub/mattermost/message
import hub/mattermost/recipient.{type Recipient}
import mattermost.{type Post}
import mattermost_command

/// What to answer. None when the command became a message of the
/// conversation, whose answer comes to the chat like any other.
pub fn run(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: Recipient,
  word: mattermost_command.Word,
) -> Result(Option(String), log.Postponed) {
  case word {
    mattermost_command.Retry -> retry(context, bot, channel, post, person)
    mattermost_command.Undo ->
      conversation.undo(context, bot, person, message.key(post))
      |> result.map(Some)
    mattermost_command.Compact ->
      conversation.compact(context, bot, person) |> result.map(Some)
    mattermost_command.Help -> Ok(Some(help(person)))
  }
}

fn retry(
  context: Context,
  bot: Mattermost,
  channel: String,
  post: Post,
  person: Recipient,
) -> Result(Option(String), log.Postponed) {
  use session_id <- result.try(conversation.open(context, bot, person.id))
  let sent =
    chat_command.retry(context, session_id, person.id, message.key(post), fn(_) {
      None
    })
  case sent {
    Ok(chat_command.Retried(receipt)) ->
      mattermost.accepted(
        bot.store,
        post.id,
        channel,
        post.user_id,
        person.id,
        session_id,
        receipt.sequence,
      )
      |> log.failed("a retry")
      |> result.replace(None)
    Ok(chat_command.NothingToRetry) ->
      Ok(Some(conversation.nothing_to_undo(person)))
    Ok(chat_command.RetryBusy) -> Ok(Some(conversation.busy(person)))
    Error(reason) ->
      message.refusal(context, bot, person, reason) |> result.map(Some)
  }
}

fn help(person: Recipient) -> String {
  recipient.say(
    person.language,
    "Commands, each alone in a message:\n"
      <> "stop: stop what runs now\n"
      <> "retry: take the last answer back and ask again\n"
      <> "undo: take the last message and its answer back\n"
      <> "compact: summarise the earlier conversation before the next answer\n"
      <> "help: this list\n"
      <> "`model: NAME` on the first line names the model of a new conversation.",
    "Команды, каждая отдельным сообщением:\n"
      <> "stop: остановить то, что выполняется\n"
      <> "retry: убрать последний ответ и спросить ещё раз\n"
      <> "undo: убрать последнее сообщение и ответ на него\n"
      <> "compact: сжать ранний разговор в сводку перед следующим ответом\n"
      <> "help: этот список\n"
      <> "`model: NAME` в первой строке задаёт модель новой беседы.",
  )
}
