//// The bot translates its own words, not the words or commands inside a card.

import approvals
import gleam/option.{Some}
import gleam/string
import hub/answer
import hub/answer_note
import hub/approval_api
import hub/mattermost/chat
import hub/mattermost/confirm
import hub/mattermost/notes
import hub/mattermost/question
import hub/mattermost/recipient
import hub/mattermost/settings
import hub/send_reply
import mattermost
import people
import questions

pub fn a_russian_question_preserves_options_and_the_answer_command_test() -> Nil {
  let asked =
    questions.Question(
      id: "ask:1",
      turn_id: "turn",
      text: "Which month?",
      options: ["November", "December"],
      fallback: "November",
      state: questions.Open,
      expires_at: "2026-12-05T13:04:57.123456Z",
    )
  let card = question.text(mattermost.on_telegram, asked, people.Russian)
  assert string.starts_with(card, "Агент спрашивает:\n")
  assert string.contains(
    card,
    "Which month?\n\n1. November  (если не ответить)\n2. December",
  )
  assert string.contains(card, "`answer`")
  assert string.contains(card, "05.12.2026, 13:04:57 UTC")
}

pub fn mixed_recipients_do_not_share_the_last_preference_test() -> Nil {
  let preference = fn(id) {
    case id {
      "ira" -> Ok(Some("ru"))
      "sam" -> Ok(Some("en"))
      "unknown" -> Ok(Some("fr"))
      _ -> Ok(option.None)
    }
  }
  let ask = fn(id) {
    let person = recipient.lookup(id, preference)
    recipient.deadline(person.language, "2026-12-05T13:04:57.123456Z")
  }
  assert ask("ira") == "05.12.2026, 13:04:57 UTC"
  assert ask("unset") == "2026-12-05 13:04:57 UTC"
  assert ask("sam") == "2026-12-05 13:04:57 UTC"
  assert ask("ira") == "05.12.2026, 13:04:57 UTC"
  assert ask("unknown") == "2026-12-05 13:04:57 UTC"
}

pub fn approved_whatsapp_templates_can_be_configured_in_both_languages_test() -> Nil {
  let configured =
    settings.read(fn(name) {
      case name {
        "KUMONREN_WHATSAPP_TEMPLATE" -> Some("waiting:en_US,notice:ru")
        "KUMONREN_WHATSAPP_TOKEN" -> Some("EAAG-x_1")
        "KUMONREN_WHATSAPP_PHONE_ID" -> Some("1555")
        "KUMONREN_WHATSAPP_APP_SECRET" -> Some("s")
        "KUMONREN_WHATSAPP_VERIFY_TOKEN" -> Some("v")
        _ -> option.None
      }
    })
  let assert Ok(Some(settings.WhatsApp(templates:, ..))) = configured
  let language = fn(account) {
    case account {
      "a" -> people.Russian
      _ -> people.English
    }
  }
  let assert Some(notice) = chat.template(templates, language)
  assert notice("a") == #("notice", "ru")
  assert notice("b") == #("waiting", "en_US")
  let assert Some(single) = chat.template([#("waiting", "en_US")], language)
  assert single("a") == #("waiting", "en_US")
}

pub fn only_the_hubs_disclosure_is_translated_test() -> Nil {
  let original = "{\"text\":\"Answered by local (spare model).\"}"
  let stored =
    answer_note.store(original, ["Answered by local (spare model)."], [])
  let #(body, lines) = answer_note.read(stored)
  let text = notes.russian(answer_note.separate(body, lines, []))
  assert answer.personal(text)
    == Ok(
      "Ответила резервная модель local.\n\nAnswered by local (spare model).",
    )
}

pub fn an_unanswered_question_does_not_change_the_agent_reply_test() -> Nil {
  let detail = answer_note.Unanswered(questions.Lapse("Which month?", "May"))
  let original = "{\"text\":\"The plan ended.\\n\\nMay\"}"
  let stored = answer_note.store(original, [], [answer_note.english(detail)])
  assert answer.personal(
      notes.russian(answer_note.separate(stored, [], [detail])),
    )
    == Ok(
      "Ответ на вопрос «Which month?» не поступил вовремя. Использован вариант по умолчанию: May.\n\nThe plan ended.\n\nMay",
    )
  assert notes.russian(answer_note.separate(original, [], [detail])) == original
}

pub fn plan_failures_translate_only_the_platform_reason_test() -> Nil {
  let why = notes.plan_failure
  assert why("nobody knows whether it was made")
    == "неизвестно, был ли выполнен вызов"
  assert why("the tool failed: nobody knows whether it was made")
    == "ошибка инструмента: nobody knows whether it was made"
  assert why("the tool failed, without a text")
    == "инструмент не выполнил вызов и не сообщил причину"
  assert why("the tool needs input that we cannot give")
    == "инструмент запросил данные, которые невозможно предоставить"
  assert why("not sent: the gateway failed")
    == "вызов не отправлен: ошибка шлюза"
  assert why("not sent: the gateway gave no clear answer")
    == "вызов не отправлен: нет однозначного ответа от шлюза"
  assert why("not sent: the hub refused it: no_key")
    == "хаб отклонил вызов: no_key"
  assert string.starts_with(
    why(send_reply.rejected(403)),
    "сервер инструмента отклонил вызов (HTTP 403)",
  )
  assert why("there was no answer after 5 minutes")
    == "за 5 мин ответа не поступило"
  assert why("/status was still \"running\" after 5 minutes")
    == "через 5 мин значение /status по-прежнему равно \"running\""
  assert why("/status is \"bad and not good\" and not \"ok\"")
    == "значение /status равно \"bad and not good\", ожидалось \"ok\""
  assert why("the answer is not there or no simple value. Expected 2")
    == "ответ отсутствует или не является простым значением, ожидалось 2"
  assert why(
      "the tool failed. Its message is not shown: it is not what the tool is allowed to show",
    )
    == "ошибка инструмента: сообщение скрыто правилами вывода"
  assert why(
      "done. The answer is not shown: it is not what the tool is allowed to show",
    )
    == "вызов выполнен, ответ скрыт правилами вывода"
  assert why(
      "done. The answer is not here: it has 300000 bytes, the limit is 262144",
    )
    == "вызов выполнен, размер ответа — 300000 байт при лимите 262144"
  assert why("Owner: Ada, try later") == "Owner: Ada, try later"
}

pub fn approval_warnings_and_commands_respect_the_recipient_test() -> Nil {
  let question =
    approvals.Question(
      request_id: "send:123456789",
      turn_id: "turn",
      tool: "call_tools",
      arguments: "Send `this` to Jo",
      action_digest: "digest",
      state: approvals.Open,
      expires_at: "2026-12-05T13:04:57.123456Z",
    )
  let card = approval_api.Card(question, approval_api.OutcomeUnknown, [], False)
  let russian = confirm.text(mattermost.on_slack, card, people.Russian)
  assert string.starts_with(russian, "Разрешить эти вызовы?")
  assert string.contains(russian, question.arguments)
  assert string.contains(russian, "*Результат предыдущего вызова")
  assert string.contains(
    russian,
    "`approve send:12345678` или `deny send:12345678`",
  )
  let named = approval_api.Card(..card, waits_for: ["Jo", "Sam"])
  let restricted = confirm.text(mattermost.on_slack, named, people.Russian)
  assert string.contains(restricted, "Jo, Sam")
  assert !string.contains(restricted, "`approve")
  let huge =
    approvals.Question(
      ..question,
      arguments: string.repeat("я", mattermost.message_limit),
    )
  let long =
    confirm.text(
      mattermost.on_slack,
      approval_api.Card(..card, question: huge),
      people.Russian,
    )
  assert string.contains(long, "слишком длинный")
  assert !string.contains(long, "`approve")
}
