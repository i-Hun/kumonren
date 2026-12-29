//// Dictation in the public API: who pays for a recording, what the action log
//// keeps and what a client learns about the button.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/api_session_support
import hub/context
import hub/dictation_support as dictation
import hub/support
import usage
import wisp/simulate

pub fn a_recording_counts_for_its_person_until_their_limit_test() -> Nil {
  use database <- support.with_database
  let heard = process.new_subject()
  let #(context, browser, person) =
    api_session_support.company(
      dictation.dictating(support.hub(database, None), Ok("Hello"), heard),
      "Speaker",
    )
  let account = "person/" <> person
  let request =
    api_session_support.ask(browser, Post, "/api/v1/dictation")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.bit_array_body(dictation.second())
  let mark = action_log_support.mark(database)
  assert support.send(context, request) == #(200, "{\"text\":\"Hello\"}")
  let assert Ok(_) = process.receive(heard, within: 0)
  let spent = fn() {
    let assert Ok(spend) = usage.spend(database, usage.ByAccount)
    let assert [row] = list.filter(spend, fn(row) { row.key == account })
    #(row.requests, row.settled_micro, row.unsettled_micro)
  }
  assert spent() == #(1, 1000, 0)
  // Room for no second one.
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(database),
      account:,
      period: context.period,
      limit_micro: Some(1500),
    )
  assert support.send(context, request)
    == #(409, "{\"error\":\"limit_reached\"}")
  assert process.receive(heard, within: 0) == Error(Nil)
  assert spent() == #(1, 1000, 0)
  let entries =
    action_log_support.after(database, mark)
    |> action_log_support.named("dictation.request")
    |> action_log_support.targeting(account)
  assert action_log_support.who(entries)
    == [
      #("dictation.request", audit.Person(person), None, audit.Allowed),
      #("dictation.request", audit.Person(person), None, audit.Denied),
    ]
  let assert [_, refused] = entries
  assert dict.get(refused.action.facts, "reason")
    == Ok(audit.Code("person_limit_reached"))
}

pub fn a_client_learns_whether_there_is_dictation_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let me =
    simulate.request(Get, "/api/v1/me")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  let says = fn(context) { support.send(context, me).1 }
  assert string.contains(says(context), "\"dictation\":false")
  let dictating =
    dictation.dictating(context, Ok("Hello"), process.new_subject())
  assert string.contains(says(dictating), "\"dictation\":true")
}
