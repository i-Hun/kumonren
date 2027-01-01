//// `approve CODE` and `deny CODE`, written or sent by a button. The answer goes into the same record as the
//// one of the web, and the first one wins.

import approvals
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/keyed_prepared
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/reply
import mattermost
import people.{type Language}
import sessions

/// What the person wrote.
pub type Choice {
  Approve
  Deny
}

/// Characters of an approval id that a person repeats: `send:` and 8 digits.
pub const code_length = 13

/// Hex digits of the seal of a button.
const seal_length = 32

/// Nobody may approve what they cannot see whole.
pub fn text(
  surface: mattermost.Surface,
  card: approval_api.Card,
  language: Language,
) -> String {
  let whole = words(surface, card, language)
  case recipient.limit(language, whole) == whole {
    True -> whole
    False -> on_web(surface, language)
  }
}

/// The buttons of that text. They answer this question about exactly this
/// action, for this person: another card, also a later one of the same turn, and
/// another person do not take them. Who may not answer here gets none.
pub fn buttons(
  surface: mattermost.Surface,
  card: approval_api.Card,
  person: Recipient,
) -> List(mattermost.Attachment) {
  let question = card.question
  let button = fn(english, russian, command) {
    mattermost.Button(
      label: recipient.say(person.language, english, russian),
      value: command
        <> string.slice(question.request_id, 0, code_length)
        <> "."
        <> seal(question.request_id, question.action_digest, person.id),
    )
  }
  let deny = button("Deny", "Отклонить", "deny ")
  let whole =
    text(surface, card, person.language)
    == words(surface, card, person.language)
  case whole, card.waits_for, card.private_review {
    True, [], False -> [button("Approve", "Разрешить", "approve "), deny]
    True, [], True -> [deny]
    True, [_, ..], _ | False, _, _ -> []
  }
}

fn seal(request_id: String, action_digest: String, person: String) -> String {
  let bound = string.join([request_id, action_digest, person], "\n")
  crypto.hash(crypto.Sha256, <<bound:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(0, seal_length)
}

/// Do not translate any of the arguments: these are exactly what is approved.
fn words(
  surface: mattermost.Surface,
  card: approval_api.Card,
  language: Language,
) -> String {
  let question = card.question
  let code = string.slice(question.request_id, 0, code_length)
  let title = case language {
    people.English -> approval_api.title(question)
    people.Russian ->
      case approval_api.is_group(question) {
        True -> "Разрешить эти вызовы?"
        False -> "Разрешить вызов " <> question.tool <> "?"
      }
  }
  let warning = case card.earlier_calls {
    approval_api.OutcomeUnknown ->
      mattermost.strong(
        surface,
        recipient.say(
          language,
          "The outcome of an earlier call of this tool is unknown: it may have been sent.",
          "Результат предыдущего вызова этого инструмента неизвестен: запрос мог быть отправлен.",
        ),
      )
      <> "\n"
    approval_api.OutcomesKnown -> ""
  }
  title
  <> "\n"
  <> mattermost.code_block(surface, question.arguments)
  <> recipient.say(language, "\nAnswer before ", "\nОтветьте до ")
  <> recipient.deadline(language, question.expires_at)
  <> "\n"
  <> warning
  <> case card.private_review, card.waits_for {
    True, _ ->
      review_on_web(surface, language)
      <> recipient.say(language, " To deny, reply ", " Для отказа ответьте ")
      <> "`deny "
      <> code
      <> "`."
    False, [] ->
      recipient.say(language, "Reply ", "Ответьте ")
      <> "`approve "
      <> code
      <> "`"
      <> recipient.say(language, " or ", " или ")
      <> "`deny "
      <> code
      <> "`"
    False, names ->
      recipient.say(
        language,
        "Only these people can allow it, on the Approvals page of the web: ",
        "Разрешить действие могут только эти пользователи на странице «Согласования» на сайте: ",
      )
      <> string.join(names, ", ")
  }
}

fn on_web(surface: mattermost.Surface, language: Language) -> String {
  recipient.say(
    language,
    "A confirmation is waiting that is too long to show here. Answer it on the web, in the conversation `",
    "Запрос на подтверждение слишком длинный для чата. Ответьте на него на сайте в беседе `",
  )
  <> mattermost.conversation(surface)
  <> "`."
}

fn review_on_web(surface: mattermost.Surface, language: Language) -> String {
  recipient.say(
    language,
    "To approve, review the private request in the web conversation `",
    "Для одобрения просмотрите закрытый запрос на сайте в беседе `",
  )
  <> mattermost.conversation(surface)
  <> "`."
}

fn unknown(language: Language) -> String {
  recipient.say(
    language,
    "No such confirmation.",
    "Запрос на подтверждение не найден.",
  )
}

fn answered(language: Language) -> String {
  recipient.say(
    language,
    "This confirmation was already answered.",
    "На этот запрос уже ответили.",
  )
}

fn expired(language: Language) -> String {
  recipient.say(
    language,
    "This confirmation has expired.",
    "Срок подтверждения истёк.",
  )
}

/// What to tell the person, or an error to try the post again later. Only a
/// card that this account got in this channel counts, and only while the
/// account still belongs to the person it was shown to.
pub fn answer(
  context: Context,
  bot: Mattermost,
  channel: String,
  account: String,
  person: Recipient,
  choice: Choice,
  code: String,
) -> Result(String, log.Postponed) {
  let #(code, pressed) = case string.split_once(string.lowercase(code), ".") {
    Ok(#(code, seal)) -> #(code, Some(seal))
    Error(Nil) -> #(string.lowercase(code), None)
  }
  use messages <- result.try(case string.length(code) >= code_length {
    True ->
      mattermost.cards(bot.store, account, channel, code)
      |> log.failed("the cards")
    False -> Ok([])
  })
  let shown =
    list.filter(messages, fn(message) {
      message.person_id == person.id
      && case pressed, message.card {
        None, _ -> True
        Some(given), Some(card) ->
          given == seal(card.approval_id, card.action_digest, person.id)
        Some(_), None -> False
      }
    })
  case shown {
    [message] ->
      case message.card {
        Some(card) -> {
          use owner <- result.try(
            access.owner(context, message.session_id)
            |> log.failed("the owner of a session"),
          )
          case owner == person.id {
            True -> decide(context, person, message.session_id, card, choice)
            False -> Ok(unknown(person.language))
          }
        }
        None -> Ok(unknown(person.language))
      }
    _ -> Ok(unknown(person.language))
  }
}

fn decide(
  context: Context,
  person: Recipient,
  session_id: String,
  card: mattermost.Card,
  choice: Choice,
) -> Result(String, log.Postponed) {
  use found <- result.try(
    approvals.find_question(context.database, card.approval_id)
    |> log.failed("a question"),
  )
  case found {
    Some(question) -> {
      let to =
        approval_api.Answer(
          person.id,
          session_id,
          question.turn_id,
          card.approval_id,
        )
      let #(decision, done) = case choice {
        Approve -> #(
          approvals.Approve,
          recipient.say(person.language, "Approved.", "Одобрено."),
        )
        Deny -> #(
          approvals.Deny,
          recipient.say(person.language, "Denied.", "Отклонено."),
        )
      }
      let web_review =
        choice == Approve
        && question.tool == keyed_prepared.tool
        && keyed_prepared.is_private(question.arguments)
      case approval_api.settle(context, to, decision, card.action_digest) {
        Ok(reply.Applied) -> Ok(done)
        Ok(reply.Replayed) -> Ok(answered(person.language))
        Error(failure) ->
          refused(failure, question.state, person.language, web_review)
      }
    }
    None -> Ok(unknown(person.language))
  }
}

fn refused(
  failure: approval_api.Failure,
  state: approvals.QuestionState,
  language: Language,
  web_review: Bool,
) -> Result(String, log.Postponed) {
  case failure {
    approval_api.Question(refusal) ->
      case refusal {
        approvals.TryAgain -> Error(log.NoAnswer)
        approvals.Expired -> Ok(expired(language))
        approvals.AlreadyDecided | approvals.AlreadyUsed ->
          Ok(answered(language))
        approvals.Invalid(_)
        | approvals.DeniedByMode
        | approvals.RequestIdReused
        | approvals.UnknownRequest
        | approvals.NotAnApprover
        | approvals.Cancelled
        | approvals.Denied
        | approvals.NotDecided
        | approvals.Failed(_) -> Ok(unknown(language))
        approvals.ApprovalStale ->
          case web_review {
            True ->
              Ok(recipient.say(
                language,
                "Open the conversation on the web to review and approve the private request.",
                "Откройте беседу на сайте, чтобы просмотреть и одобрить закрытый запрос.",
              ))
            False -> Ok(unknown(language))
          }
      }
    approval_api.Turn(refusal) ->
      case refusal {
        sessions.TryAgain -> Error(log.NoAnswer)
        // The turn ended: say what became of the question.
        sessions.TurnFinished ->
          Ok(case state {
            approvals.Approved | approvals.Denial | approvals.Used ->
              answered(language)
            approvals.Lapsed -> expired(language)
            approvals.Open | approvals.Withdrawn -> unknown(language)
          })
        sessions.ModelNotSelected
        | sessions.OtherModel
        | sessions.OtherAgent
        | sessions.ModelUnavailable
        | sessions.AgentQuarantined
        | sessions.InvalidSessionId
        | sessions.InvalidRequestKey
        | sessions.InvalidTurnId
        | sessions.InvalidClaimKey
        | sessions.InvalidCode
        | sessions.InvalidSandboxName
        | sessions.InvalidClaimNumber
        | sessions.InvalidLease
        | sessions.InvalidSequence
        | sessions.EmptyText
        | sessions.EmptyAnswer
        | sessions.NullCharacter
        | sessions.TextTooLong(_)
        | sessions.RequestKeyReused
        | sessions.SharedConversation
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.ClaimLost
        | sessions.TurnStopped
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.StoreDefect(_) -> {
          let _ = log.failed(Error(refusal), "an answer")
          Ok(unknown(language))
        }
      }
  }
}
