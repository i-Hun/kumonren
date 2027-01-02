//// The bot on WhatsApp, against a stand-in of its Cloud API: the signed webhook,
//// the messages and files of the bot, the 24 hours and the same rules as on
//// Mattermost.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/http
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/chat
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost_support.{type Hub}
import hub/router
import hub/send_support
import hub/support
import hub/whatsapp_stand_in.{type Stand, Called}
import mattermost
import pog
import sessions
import wisp/simulate

const secret = "app-secret"

const verify_token = "verify-token"

/// An account of WhatsApp that writes to the bot, and the hub that it calls.
type WhatsApp {
  WhatsApp(hub: Hub, stand: Stand, context: Context, account: String)
}

fn with_whatsapp(
  template: Option(#(String, String)),
  run: fn(WhatsApp) -> Nil,
) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- whatsapp_stand_in.run
  let api =
    mattermost.whatsapp(
      hub.database,
      mattermost.whatsapp_cloud(
        stand.url,
        stand.url <> "/files/",
        whatsapp_stand_in.token,
        whatsapp_stand_in.phone_id,
        chat.notices(hub.database, option.values([template])),
      ),
    )
  let context =
    Context(
      ..hub.context,
      chats: [Mattermost(mattermost.postgres(hub.database, api.surface), api)],
      whatsapp: Some(settings.Webhook(
        whatsapp_stand_in.phone_id,
        secret,
        verify_token,
      )),
    )
  let account = support.fresh("US.")
  run(WhatsApp(hub:, stand:, context:, account:))
}

fn now(whatsapp: WhatsApp) -> Int {
  whatsapp.context.clock.now()
}

/// The body of one call of the webhook with these messages and statuses.
fn call(number: String, messages: List(Json), statuses: List(Json)) -> String {
  let value =
    json.object([
      #("metadata", json.object([#("phone_number_id", json.string(number))])),
      #("messages", json.preprocessed_array(messages)),
      #("statuses", json.preprocessed_array(statuses)),
    ])
  let change = json.object([#("value", value)])
  let entry = json.object([#("changes", json.preprocessed_array([change]))])
  json.object([#("entry", json.preprocessed_array([entry]))])
  |> json.to_string
}

fn message(
  whatsapp: WhatsApp,
  written: Int,
  kind: String,
  content: Json,
) -> Json {
  json.object([
    #("id", json.string(support.fresh("wamid.HBg+/") <> "==")),
    #("from_user_id", json.string(whatsapp.account)),
    #("timestamp", json.string(string.inspect(written))),
    #("type", json.string(kind)),
    #(kind, content),
  ])
}

fn text(whatsapp: WhatsApp, written: Int, words: String) -> Json {
  let content = json.object([#("body", json.string(words))])
  message(whatsapp, written, "text", content)
}

fn signature(body: String) -> String {
  "sha256="
  <> string.lowercase(
    bit_array.base16_encode(
      crypto.hmac(<<body:utf8>>, crypto.Sha256, <<secret:utf8>>),
    ),
  )
}

/// The status of a call of the webhook with this signature.
fn post(context: Context, body: String, signature: String) -> Int {
  let request =
    simulate.request(http.Post, "/webhooks/whatsapp")
    |> simulate.string_body(body)
    |> simulate.header("x-hub-signature-256", signature)
  router.handle(request, context).status
}

fn deliver(whatsapp: WhatsApp, body: String) -> Nil {
  assert post(whatsapp.context, body, signature(body)) == 200
}

fn write(whatsapp: WhatsApp, words: String) -> Nil {
  let written = text(whatsapp, now(whatsapp), words)
  deliver(whatsapp, call(whatsapp_stand_in.phone_id, [written], []))
}

/// What the bot posted to this account since the last look.
fn said(whatsapp: WhatsApp) -> List(String) {
  called(whatsapp, "/" <> whatsapp_stand_in.phone_id <> "/messages")
}

fn called(whatsapp: WhatsApp, path: String) -> List(String) {
  mattermost_support.drain(whatsapp.stand.seen)
  |> list.filter_map(fn(seen) {
    let Called(found, body) = seen
    case found == path && string.contains(body, whatsapp.account) {
      True -> Ok(body)
      False -> Error(Nil)
    }
  })
}

fn pass(whatsapp: WhatsApp) -> List(String) {
  poller.pass(whatsapp.context)
  said(whatsapp)
}

fn linked(whatsapp: WhatsApp) -> String {
  linked_to(whatsapp, support.fresh("person"))
}

fn linked_to(whatsapp: WhatsApp, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(whatsapp.hub.store, person)
  write(whatsapp, "link " <> code)
  let assert [reply] = pass(whatsapp)
  assert string.contains(reply, "This account is linked")
  person
}

pub fn the_webhook_takes_only_calls_of_the_app_test() -> Nil {
  use whatsapp <- with_whatsapp(None)
  let ask = fn(context, token) {
    let request =
      simulate.request(
        http.Get,
        "/webhooks/whatsapp?hub.mode=subscribe&hub.challenge=1158&hub.verify_token="
          <> token,
      )
    let response = router.handle(request, context)
    #(response.status, simulate.read_body(response))
  }
  assert ask(whatsapp.context, verify_token) == #(200, "1158")
  assert ask(whatsapp.context, "guess").0 == 401
  let body =
    call(whatsapp_stand_in.phone_id, [text(whatsapp, now(whatsapp), "hi")], [])
  assert post(whatsapp.context, body, "sha256=00") == 401
  assert post(whatsapp.context, body, signature(body <> " ")) == 401
  assert pass(whatsapp) == []
  // Without the bot there is no such address.
  let without = Context(..whatsapp.context, whatsapp: None)
  assert ask(without, verify_token).0 == 404
  assert post(without, body, signature(body)) == 404
}

pub fn nobody_is_answered_before_they_link_test() -> Nil {
  use whatsapp <- with_whatsapp(None)
  let written = text(whatsapp, now(whatsapp), "hello")
  let body = call(whatsapp_stand_in.phone_id, [written], [])
  deliver(whatsapp, body)
  let assert [reply] = pass(whatsapp)
  assert string.contains(reply, "not linked")
  assert string.contains(reply, "\"recipient\":\"" <> whatsapp.account)
  assert string.contains(reply, "\"preview_url\":false")
  // Meta sends a call again until it hears 200: handled once.
  deliver(whatsapp, body)
  assert pass(whatsapp) == []
  // A group of the account, or another number of the app, is never read.
  let group =
    json.object([
      #("id", json.string(support.fresh("wamid.HBg+/") <> "==")),
      #("from_user_id", json.string(whatsapp.account)),
      #("group_id", json.string("G1")),
      #("timestamp", json.string(string.inspect(now(whatsapp)))),
      #("type", json.string("text")),
      #("text", json.object([#("body", json.string("in a group"))])),
    ])
  deliver(whatsapp, call(whatsapp_stand_in.phone_id, [group], []))
  let other = text(whatsapp, now(whatsapp), "to another number")
  deliver(whatsapp, call("999", [other], []))
  assert pass(whatsapp) == []
}

pub fn a_confirmation_is_answered_the_answer_comes_and_stop_works_test() -> Nil {
  use whatsapp <- with_whatsapp(None)
  let approver = company_people.someone(whatsapp.hub.database, "WhatsApp user")
  let person = linked_to(whatsapp, approver.id)
  write(whatsapp, "stop")
  let assert [nothing] = pass(whatsapp)
  assert string.contains(nothing, "Nothing is running.")
  let question = support.fresh("confirmation")
  write(whatsapp, question)
  assert pass(whatsapp) == []
  let turn = mattermost_support.claim(whatsapp.hub, question)
  assert send_support.send(whatsapp.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(whatsapp.context, turn)
  let assert [card, buttons] = pass(whatsapp)
  let assert Ok(#(_, rest)) = string.split_once(card, "approve ")
  let code = string.slice(rest, 0, 13)
  // The button sends the same word with more to it.
  let assert Ok(#(_, rest)) = string.split_once(buttons, "\"id\":\"approve ")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  assert string.starts_with(value, code <> ".")
  write(whatsapp, "approve " <> value)
  let assert [approved] = pass(whatsapp)
  assert string.contains(approved, "Approved.")
  write(whatsapp, "stop")
  let assert [stopping, ..] = pass(whatsapp)
  assert string.contains(stopping, "Stopping.")
  let assert Ok(session) =
    whatsapp.context.conversations.find(person, "whatsapp")
  let assert Ok([entry]) =
    sessions.read_session(whatsapp.context.turns, session_id: session)
  let assert Some(found) = entry.turn
  assert found.state == sessions.Stopping || found.state == sessions.Stopped
}

/// The account wrote last more than 24 hours ago.
fn silent_for_a_day(whatsapp: WhatsApp) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update mattermost.whatsapp_chat set written_ms = written_ms - 90000000"
      <> " where channel_id = $1",
    )
    |> pog.parameter(pog.text(whatsapp.account))
    |> pog.execute(whatsapp.hub.database)
  Nil
}

pub fn after_24_hours_the_answer_waits_for_the_account_test() -> Nil {
  use whatsapp <- with_whatsapp(Some(#("waiting", "en_US")))
  let person = linked(whatsapp)
  let question = support.fresh("long question")
  write(whatsapp, question)
  assert pass(whatsapp) == []
  silent_for_a_day(whatsapp)
  mattermost_support.finish(
    whatsapp.hub,
    mattermost_support.claim(whatsapp.hub, question),
  )
  // Only the approved template goes out, and only once.
  let assert [notice] = pass(whatsapp)
  assert string.contains(notice, "\"type\":\"template\"")
  assert string.contains(notice, "\"name\":\"waiting\"")
  assert string.contains(notice, "\"code\":\"en_US\"")
  assert !string.contains(notice, "the answer")
  assert pass(whatsapp) == []
  let assert Ok(Some(held)) =
    mattermost.whatsapp_not_sent(whatsapp.hub.database, person)
  assert held.why == "reply_window"
  // The button of the template opens the chat and starts no turn.
  let tap = message(whatsapp, now(whatsapp), "button", json.object([]))
  deliver(whatsapp, call(whatsapp_stand_in.phone_id, [tap], []))
  let assert [answer] = pass(whatsapp)
  assert string.contains(answer, "```\\nthe answer\\n```")
  assert mattermost.whatsapp_not_sent(whatsapp.hub.database, person) == Ok(None)
  let assert Ok(session) =
    whatsapp.context.conversations.find(person, "whatsapp")
  let assert Ok([_]) =
    sessions.read_session(whatsapp.context.turns, session_id: session)
  Nil
}

pub fn a_template_that_meta_refuses_is_tried_once_test() -> Nil {
  use whatsapp <- with_whatsapp(Some(#("unapproved", "en_US")))
  let _ = linked(whatsapp)
  let question = support.fresh("unapproved question")
  write(whatsapp, question)
  assert pass(whatsapp) == []
  silent_for_a_day(whatsapp)
  mattermost_support.finish(
    whatsapp.hub,
    mattermost_support.claim(whatsapp.hub, question),
  )
  let assert [_] = pass(whatsapp)
  assert pass(whatsapp) == []
}

pub fn a_message_that_whatsapp_did_not_deliver_is_shown_test() -> Nil {
  use whatsapp <- with_whatsapp(None)
  let person = linked(whatsapp)
  let failed =
    json.object([
      #("status", json.string("failed")),
      #("recipient_user_id", json.string(whatsapp.account)),
      #(
        "errors",
        json.preprocessed_array([
          json.object([#("code", json.int(131_026))]),
        ]),
      ),
    ])
  deliver(whatsapp, call(whatsapp_stand_in.phone_id, [], [failed]))
  let assert Ok(Some(held)) =
    mattermost.whatsapp_not_sent(whatsapp.hub.database, person)
  assert held.why == "refused:131026"
}

pub fn files_go_both_ways_test() -> Nil {
  use whatsapp <- with_whatsapp(None)
  let _ = linked(whatsapp)
  let assert [Mattermost(api:, ..)] = whatsapp.context.chats
  assert api.file("100") == Ok(Some(<<whatsapp_stand_in.file_content:utf8>>))
  assert api.file("200") == Error(mattermost.over_limit)
  let assert Error(_) = api.file("300")
  let assert Error(_) = api.upload(whatsapp.account, "tool.exe", <<1>>)
  let assert Ok(held) =
    api.upload(whatsapp.account, "a \"b\".csv", <<"1;2":utf8>>)
  // Nothing is shown before it is sent.
  assert said(whatsapp) == []
  assert api.send(whatsapp.account, "", [held]) == Ok(Nil)
  let assert [shown] = said(whatsapp)
  assert string.contains(shown, "\"document\":{\"id\":\"M1\"")
}

pub fn whatsapp_needs_its_four_settings_and_takes_the_place_of_a_chat_test() -> Nil {
  let read = fn(values) {
    settings.read(support.reader(dict.from_list(values)))
  }
  let own = [
    #("KUMONREN_WHATSAPP_TOKEN", "EAAG-x_1"),
    #("KUMONREN_WHATSAPP_PHONE_ID", "1555"),
    #("KUMONREN_WHATSAPP_APP_SECRET", "s"),
    #("KUMONREN_WHATSAPP_VERIFY_TOKEN", "v"),
  ]
  let webhook = settings.Webhook("1555", "s", "v")
  assert read(own) == Ok([settings.WhatsApp("EAAG-x_1", webhook, [])])
  assert read([#("KUMONREN_WHATSAPP_TEMPLATE", "waiting:en_US"), ..own])
    == Ok([settings.WhatsApp("EAAG-x_1", webhook, [#("waiting", "en_US")])])
  list.each(own, fn(one) {
    let without = list.filter(own, fn(other) { other != one })
    assert read(without) == Error(settings.NotSet(one.0))
  })
  // The id goes into the address of every call.
  assert read(list.key_set(own, "KUMONREN_WHATSAPP_PHONE_ID", "1/2"))
    == Error(settings.NotSuchToken("KUMONREN_WHATSAPP_PHONE_ID"))
}
