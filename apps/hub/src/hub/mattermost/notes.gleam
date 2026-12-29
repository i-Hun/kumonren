//// Translate only facts recorded by the hub, never a line that merely looks
//// like a disclosure in the model's answer. Storage and replay stay unchanged.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import hub/answer_note.{type Note}
import hub/mattermost/log
import hub/plan_reason
import people.{type Language, English, Russian}
import pog

pub fn present(
  database: pog.Connection,
  turn: String,
  language: Language,
  stored: String,
) -> Result(String, log.Postponed) {
  case language {
    English -> Ok(answer_note.present(stored))
    Russian ->
      answer_note.for_display(database, turn, stored)
      |> result.map_error(fn(response) { response.status })
      |> log.failed("the notes of a result")
      |> result.map(russian)
  }
}

pub fn russian(display: answer_note.Display) -> String {
  answer_note.add(display.original, list.map(display.notes, sentence))
}

fn sentence(note: Note) -> String {
  case note {
    answer_note.Spare(model) -> "Ответила резервная модель " <> model <> "."
    answer_note.SpareStep(model) ->
      "Один из шагов выполнила резервная модель " <> model <> "."
    answer_note.Unanswered(lapse) ->
      "Ответ на вопрос «"
      <> string.replace(lapse.text, "\n", " ")
      <> "» не поступил вовремя. Использован вариант по умолчанию: "
      <> lapse.fallback
      <> "."
    answer_note.Plan(end) -> {
      let count = int.to_string(end.done) <> " из " <> int.to_string(end.calls)
      case end.done == end.calls, end.stopped {
        True, _ -> "План выполнен. Выполнено вызовов: " <> count <> "."
        False, "" -> "План завершён. Выполнено вызовов: " <> count <> "."
        False, reason ->
          "План остановлен на вызове "
          <> int.to_string(end.done + 1)
          <> " из "
          <> int.to_string(end.calls)
          <> ", "
          <> end.tool
          <> ": "
          <> plan_failure(reason)
          <> ". Последующие вызовы не выполнялись."
      }
    }
  }
}

pub fn plan_failure(text: String) -> String {
  let subject = fn(place) {
    case place {
      "" -> "ответ"
      field -> "значение " <> field
    }
  }
  case plan_reason.read(text) {
    plan_reason.OutcomeUnknown -> "неизвестно, был ли выполнен вызов"
    plan_reason.ToolError(message) -> "ошибка инструмента: " <> message
    plan_reason.ToolSilent ->
      "инструмент не выполнил вызов и не сообщил причину"
    plan_reason.ToolNeedsInput ->
      "инструмент запросил данные, которые невозможно предоставить"
    plan_reason.HiddenError ->
      "ошибка инструмента: сообщение скрыто правилами вывода"
    plan_reason.HiddenAnswer -> "вызов выполнен, ответ скрыт правилами вывода"
    plan_reason.TooLarge(bytes, limit) ->
      "вызов выполнен, размер ответа — "
      <> bytes
      <> " байт при лимите "
      <> limit
    plan_reason.GatewayFailed -> "вызов не отправлен: ошибка шлюза"
    plan_reason.GatewayUnclear ->
      "вызов не отправлен: нет однозначного ответа от шлюза"
    plan_reason.Refused(code) -> "хаб отклонил вызов: " <> code
    plan_reason.Rejected(status) ->
      "сервер инструмента отклонил вызов (HTTP "
      <> status
      <> "). Обратитесь к администратору: возможны проблемы с ключом, превышение лимита запросов или блокировка адреса"
    plan_reason.NoAnswer(minutes) ->
      "за " <> minutes <> " мин ответа не поступило"
    plan_reason.Unchanged(place, value, minutes) ->
      "через "
      <> minutes
      <> " мин "
      <> subject(place)
      <> " по-прежнему "
      <> equals(place)
      <> value
    plan_reason.Missing(place, expected) ->
      subject(place)
      <> " отсутствует или не является простым значением, ожидалось "
      <> expected
    plan_reason.Mismatch(place, value, expected) ->
      subject(place)
      <> " "
      <> equals(place)
      <> value
      <> ", ожидалось "
      <> expected
    plan_reason.Other(raw) -> raw
  }
}

fn equals(place: String) -> String {
  case place {
    "" -> "равен "
    _ -> "равно "
  }
}
