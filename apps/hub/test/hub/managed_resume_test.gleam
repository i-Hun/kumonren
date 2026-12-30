//// A browser cannot start a managed schedule that changed after it was read.

import exception
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/api_session_support.{type Browser} as browser
import hub/context.{type Context}
import hub/sql
import hub/support
import pog
import storage
import triggers
import wisp.{type Request}
import wisp/simulate

const first = 1_767_225_600

fn revision(context: Context, browser: Browser) -> Option(Int) {
  let assert #(200, listed) =
    support.send(context, browser.ask(browser, Get, "/api/v1/triggers"))
  let version =
    decode.optional_field(
      "definition_version",
      None,
      decode.map(decode.int, Some),
      decode.success,
    )
  let assert Ok([version]) =
    json.parse(listed, decode.at(["triggers"], decode.list(version)))
  version
}

fn resume(browser: Browser, id: String, seen: Option(Int)) -> Request {
  let fields = case seen {
    None -> []
    Some(version) -> [#("definition_version", json.int(version))]
  }
  browser.ask(browser, Put, "/api/v1/triggers/" <> id <> "/paused")
  |> browser.with_key(browser.form_key)
  |> simulate.json_body(json.object([#("paused", json.bool(False)), ..fields]))
}

fn await_lock(
  tx: pog.Connection,
  done: process.Subject(a),
  tries: Int,
) -> Bool {
  let assert True = tries > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> True
    [] ->
      case process.receive(done, within: 10) {
        Ok(_) -> False
        Error(Nil) -> await_lock(tx, done, tries - 1)
      }
  }
}

pub fn resume_waiting_for_a_managed_prompt_update_is_refused_test() -> Nil {
  use database <- support.with_database
  use another <- support.with_database
  let #(context, browser, owner) =
    support.hub(database, None) |> browser.company("Schedule reviewer")
  let stage = fn(connection, prompt, previous) {
    triggers.stage_distribution_cron(
      connection,
      owner,
      "Orders",
      prompt,
      "@daily",
      "UTC",
      previous,
      first,
    )
  }
  let assert Ok(id) = stage(database, "Find orders", None)
  use <- exception.defer(fn() {
    let assert Ok(True) = triggers.remove(database, owner, id)
  })
  let seen = revision(context, browser)
  let request = resume(browser, id, seen)
  let done = process.new_subject()
  let assert Ok(blocked) = {
    use tx <- storage.transaction(another, fn(error) { error })
    let assert Ok(_) = stage(tx, "Review daily orders", Some(id))
    process.spawn(fn() { process.send(done, support.send(context, request)) })
    Ok(await_lock(tx, done, 150))
  }
  let assert True = blocked
  let assert Ok(#(status, body)) = process.receive(done, within: 3000)
  assert status == 409
  assert support.text_of(body, "error") == "trigger_definition_changed"
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  assert schedule.paused
  assert schedule.prompt == "Review daily orders"
  let fresh = revision(context, browser)
  let assert Some(_) = fresh
  assert fresh != seen
  let assert #(204, _) = support.send(context, resume(browser, id, fresh))
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  assert !schedule.paused
}

pub fn a_managed_schedule_refuses_a_resume_without_a_definition_test() -> Nil {
  use database <- support.with_database
  let #(context, browser, owner) =
    support.hub(database, None) |> browser.company("Schedule reviewer")
  let assert Ok(id) =
    triggers.stage_distribution_cron(
      database,
      owner,
      "Orders",
      "Find orders",
      "@daily",
      "UTC",
      None,
      first,
    )
  let #(status, body) = support.send(context, resume(browser, id, None))
  let assert Ok([schedule]) = triggers.of_person(database, owner)
  let assert Ok(True) = triggers.remove(database, owner, id)
  assert status == 409
  assert support.text_of(body, "error") == "trigger_definition_changed"
  assert schedule.paused
}
