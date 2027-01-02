import approval_rules
import approvals
import audit
import autonomy_store
import exception
import gleam/bit_array
import gleam/dict
import gleam/erlang/process
import gleam/http.{Get}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/action_log_support
import hub/api_session_support as browser
import hub/approval_api
import hub/autonomy
import hub/context.{type Context, Context}
import hub/keyed_get
import hub/keyed_get_support as fixture
import hub/send_support
import hub/support.{type Turn}
import mcp_hub
import person_autonomy
import storage
import wisp/simulate

const call_id = "keyed-review-call"

pub fn a_confirmed_prepared_write_runs_once_test() -> Nil {
  use hub, name, first, sent <- granted(autonomy.Reversible, filtered)
  let resumed = confirm(hub, name, first, sent, "PATCH")
  let expected = #(200, "201\n{\"id\":7}")
  assert send_prepared(hub, name, resumed) == expected
  assert send_prepared(hub, name, resumed) == expected
  sent_once(sent, "PATCH")
}

pub fn each_other_write_can_resume_with_an_explicit_rule_test() -> Nil {
  use method <- list.each(["POST", "PUT", "DELETE"])
  use hub, name, first, sent <- granted(autonomy.Full, filtered)
  fixture.choose_mode(hub, first, person_autonomy.Yolo)
  let assert Ok(Nil) =
    autonomy_store.set_tool(
      hub.database,
      "local",
      "bash",
      Some(person_autonomy.AskMe),
    )
  use <- exception.defer(fn() {
    assert autonomy_store.set_tool(hub.database, "local", "bash", None)
      == Ok(Nil)
  })
  let resumed = confirm(hub, name, first, sent, method)
  let start = action_log_support.mark(hub.database)
  assert send_prepared(hub, name, resumed) == #(200, "201\n{\"id\":7}")
  sent_once(sent, method)
  let effect = case method {
    "DELETE" -> "removal"
    _ -> "change"
  }
  let assert [entry] =
    action_log_support.after(hub.database, start)
    |> action_log_support.named("sandbox.keyed_get")
  assert dict.to_list(entry.action.facts)
    == [
      #("effect", audit.Code(effect)),
      #("host", audit.Code("api.example.com")),
    ]
}

pub fn an_uncertain_result_is_not_dispatched_again_test() -> Nil {
  use hub, name, first, sent <- granted(autonomy.Reversible, fn() {
    Error(keyed_get.TransportUnknown)
  })
  let resumed = confirm(hub, name, first, sent, "PATCH")
  assert send_prepared(hub, name, resumed).0 == 503
  assert send_prepared(hub, name, resumed).0 == 503
  sent_once(sent, "PATCH")
}

pub fn an_owner_can_review_the_exact_json_before_answering_test() -> Nil {
  use method <- list.each(["POST", "PUT", "PATCH"])
  use hub, sandbox, first, sent <- granted(autonomy.Reversible, filtered)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let hub = Context(..hub, review_vault: Some(vault))
  let text = "{\n  \"value\" : \"synthetic <text>\"\n}\n"
  let body = bit_array.base64_encode(<<text:utf8>>, True)
  assert start(hub, sandbox, first, method, [#("body", json.string(body))])
    == #(202, "")
  let assert Ok(Some(card)) = approval_api.card(hub, first.id)
  assert card.private_review
  let id = card.question.request_id
  let digest = card.question.action_digest
  let assert Ok(#(owner, session)) = approval_api.owner_of(hub, first.id)
  let assert Ok(Some(stored)) = approvals.find_question(hub.database, id)
  assert !string.contains(stored.arguments, "synthetic <text>")
  assert !string.contains(stored.arguments, body)
  let person = browser.sign_in(hub)
  let path =
    "/api/v1/sessions/"
    <> session
    <> "/turns/"
    <> first.id
    <> "/approvals/"
    <> id
  let view = browser.ask(person, Get, path) |> browser.answer(hub, _)
  assert view.status == 200
  assert response.get_header(view, "cache-control") == Ok("no-store")
  let shown = simulate.read_body(view)
  assert support.text_of(shown, "body") == text
  assert support.text_of(shown, "action_digest") == digest
  let proof = support.text_of(shown, "review_proof")
  assert !string.contains(stored.arguments, proof)

  assert browser.answer(hub, simulate.request(Get, path)).status == 401
  assert browser.answer(
      hub,
      simulate.header(
        simulate.request(Get, path),
        "authorization",
        "Bearer " <> support.access_token,
      ),
    ).status
    == 403
  let #(company, other, _) = browser.company(hub, "Review Reader")
  assert browser.answer(company, browser.ask(other, Get, path)).status == 404

  let fields = [
    #("decision", json.string("approve")),
    #("action_digest", json.string(digest)),
  ]
  let with_proof = [#("review_proof", json.string(proof)), ..fields]
  let answer = fn(path, fields) {
    support.post(path, support.access_token, "answer", fields)
  }
  let authorized = fn(request) {
    request
    |> browser.with_cookie(person.cookie)
    |> browser.with_key(person.form_key)
  }
  assert support.send(hub, authorized(answer(path, fields))).0 == 409
  assert support.send(hub, answer(path, with_proof)).0 == 409
  assert support.send(
      hub,
      authorized(answer("/api/v1/approvals/" <> id, with_proof)),
    ).0
    == 409
  assert browser.answer(
      company,
      answer(path, with_proof)
        |> browser.with_cookie(other.cookie)
        |> browser.with_key(other.form_key),
    ).status
    == 404
  assert process.receive(sent, within: 0) == Error(Nil)

  journal(hub, first, "held", [history.CallHeld(call_id)])
  let assert #(200, _) = send_support.wait(hub, first)
  let assert #(200, common) = support.read(hub, session)
  assert !string.contains(common, "synthetic <text>")
  assert !string.contains(common, proof)
  assert support.send(hub, authorized(answer(path, with_proof))).0 == 200
  assert browser.answer(hub, browser.ask(person, Get, path)).status == 404

  let resumed = send_support.resume(hub, session)
  journal(hub, resumed, "resumed", [history.CallStarted(call_id)])
  assert send_prepared(hub, sandbox, resumed) == #(200, "201")
  assert send_prepared(hub, sandbox, resumed) == #(200, "201")
  assert process.receive(sent, within: 0)
    == Ok(#(method, "https://93.184.216.34/status", Some(text)))
  assert process.receive(sent, within: 0) == Error(Nil)
  let assert Ok([entry]) =
    audit.exact_actions(
      hub.database,
      name: "approval.requested",
      target: id,
      actor: audit.Engine,
      on_behalf_of: Some(owner),
      outcome: audit.Done,
    )
  assert !string.contains(string.inspect(entry), "synthetic <text>")
  assert !string.contains(string.inspect(entry), "synthetic-token")
  assert !string.contains(string.inspect(entry), proof)
}

pub fn a_private_answer_waits_for_readable_storage_but_can_still_be_denied_test() -> Nil {
  use hub, sandbox, first, sent <- granted(autonomy.Reversible, filtered)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let assert Ok(other_vault) = mcp_hub.vault(string.repeat("w", 32))
  let available = Context(..hub, review_vault: Some(vault))
  let body = bit_array.base64_encode(<<"{\"fixture\":true}":utf8>>, True)
  assert start(available, sandbox, first, "POST", [#("body", json.string(body))])
    == #(202, "")
  let assert Ok(Some(card)) = approval_api.card(available, first.id)
  let q = card.question
  let assert Ok(#(_, session)) = approval_api.owner_of(available, first.id)
  let path =
    "/api/v1/sessions/"
    <> session
    <> "/turns/"
    <> first.id
    <> "/approvals/"
    <> q.request_id
  let owner = browser.sign_in(available)
  let view = browser.ask(owner, Get, path) |> browser.answer(available, _)
  assert view.status == 200
  let proof = support.text_of(simulate.read_body(view), "review_proof")
  let request = fn(decision) {
    support.post(path, support.access_token, "answer", [
      #("decision", json.string(decision)),
      #("action_digest", json.string(q.action_digest)),
      #("review_proof", json.string(proof)),
    ])
    |> browser.with_cookie(owner.cookie)
    |> browser.with_key(owner.form_key)
  }
  journal(available, first, "held", [history.CallHeld(call_id)])
  let assert #(200, _) = send_support.wait(available, first)
  list.each([None, Some(other_vault)], fn(review_vault) {
    let unavailable = Context(..hub, review_vault:)
    assert support.send(unavailable, request("approve")).0 == 503
    let assert Ok(Some(stored)) =
      approvals.find_question(hub.database, q.request_id)
    assert stored.state == approvals.Open
  })
  let #(status, claimed) = support.claim(hub, support.fresh("claim"))
  assert status == 204 || support.text_of(claimed, "turn_id") != first.id
  assert support.send(Context(..hub, review_vault: None), request("deny")).0
    == 200
  let assert Ok(Some(denied)) =
    approvals.find_question(hub.database, q.request_id)
  assert denied.state == approvals.Denial
  assert process.receive(sent, within: 0) == Error(Nil)
}

pub fn json_requiring_review_is_refused_without_a_vault_or_past_the_limit_test() -> Nil {
  use size <- list.each([1, 65_537])
  use hub, sandbox, first, sent <- granted(autonomy.Reversible, filtered)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let hub = case size {
    1 -> hub
    _ -> Context(..hub, review_vault: Some(vault))
  }
  let text = string.repeat(" ", size - 1) <> "0"
  let body = bit_array.base64_encode(<<text:utf8>>, True)
  assert start(hub, sandbox, first, "POST", [#("body", json.string(body))]).0
    == 403
  assert approval_api.card(hub, first.id) == Ok(None)
  assert process.receive(sent, within: 0) == Error(Nil)
}

pub fn filtered() -> Result(
  #(Int, option.Option(BitArray)),
  keyed_get.DispatchFailure,
) {
  Ok(#(201, Some(<<"{\"id\":7,\"ignored\":\"synthetic-token\"}":utf8>>)))
}

pub type Sent =
  process.Subject(#(String, String, option.Option(String)))

pub fn granted(
  level: autonomy.Autonomy,
  answer: fn() ->
    Result(#(Int, option.Option(BitArray)), keyed_get.DispatchFailure),
  run: fn(Context, String, Turn, Sent) -> Nil,
) -> Nil {
  use hub, name, first, _ <- fixture.personal
  let sent = process.new_subject()
  let assert Ok(grants) =
    fixture.grants("unused")
    |> string.replace("[\"GET\"]", "[\"POST\",\"PUT\",\"PATCH\",\"DELETE\"]")
    |> string.replace(
      "\"token_file\":",
      "\"response_fields\":[\"id\"],\"token_file\":",
    )
    |> keyed_get.parse
  let transport =
    keyed_get.Client(
      ..hub.keyed_get,
      grants:,
      read: fn(_) { Ok("synthetic-token") },
      send: fn(outgoing: keyed_get.Outgoing) {
        process.send(sent, #(outgoing.method, outgoing.url, outgoing.body))
        answer()
      },
    )
  let hub = Context(..hub, autonomy: level, keyed_get: transport)
  run(hub, name, first, sent)
}

fn start(
  hub: Context,
  name: String,
  first: Turn,
  method: String,
  extra: List(#(String, json.Json)),
) -> #(Int, String) {
  let call =
    history.ToolCall(
      call_id,
      "bash",
      "{\"command\":\"kumonren-get synthetic\"}",
    )
  journal(hub, first, "started", [
    history.Said(history.ModelReply("", "", [call])),
    history.CallStarted(call_id),
  ])
  let original = fixture.admit(hub, name, first, "command")
  let waiting =
    callback(hub, name, first, original, "keyed-get", [
      #("key", json.string("health")),
      #("host", json.string(fixture.host)),
      #("method", json.string(method)),
      #("path", json.string("/status")),
      ..extra
    ])
  assert fixture.finish(hub, original) == 204
  waiting
}

pub fn confirm(
  hub: Context,
  name: String,
  first: Turn,
  sent: Sent,
  method: String,
) -> Turn {
  assert start(hub, name, first, method, []) == #(202, "")
  assert process.receive(sent, within: 0) == Error(Nil)
  let assert Ok(Some(card)) = approval_api.card(hub, first.id)
  assert string.contains(
    card.question.arguments,
    "https://api.example.com/status",
  )
  assert string.contains(card.question.arguments, method)
  assert !string.contains(card.question.arguments, "synthetic-token")
  let assert Ok(#(person, session)) = approval_api.owner_of(hub, first.id)
  assert approval_rules.asked_of(hub.database, card.question.request_id)
    == Ok([person])
  let to =
    approval_api.Answer(person, session, first.id, card.question.request_id)
  // An answer can reach the hub before the engine has released its claim.
  let assert Ok(_) =
    approval_api.settle(hub, to, approvals.Approve, card.question.action_digest)
  journal(hub, first, "held", [history.CallHeld(call_id)])
  let assert #(200, _) = send_support.wait(hub, first)
  let resumed = send_support.resume(hub, session)
  assert resumed.id == first.id
  assert resumed.token != first.token
  journal(hub, resumed, "resumed", [history.CallStarted(call_id)])
  resumed
}

fn send_prepared(hub: Context, name: String, turn: Turn) -> #(Int, String) {
  let next = fixture.admit(hub, name, turn, "command")
  assert callback(hub, name, turn, next, "keyed-target", [])
    == #(200, fixture.host)
  let reply =
    callback(hub, name, turn, next, "keyed-resume", [
      #("host", json.string(fixture.host)),
    ])
  assert fixture.finish(hub, next) == 204
  reply
}

fn sent_once(sent: Sent, method: String) -> Nil {
  assert process.receive(sent, within: 0)
    == Ok(#(method, "https://93.184.216.34/status", None))
  assert process.receive(sent, within: 0) == Error(Nil)
}

pub fn callback(
  hub: Context,
  sandbox: String,
  turn: Turn,
  operation: String,
  path: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.send(
    hub,
    support.post(
      "/internal/v1/sandbox-operations/" <> path,
      fixture.launcher,
      "call",
      [
        #("operation_id", json.string(operation)),
        #("turn_id", json.string(turn.id)),
        #("token", json.string(turn.token)),
        #("sandbox", json.string(sandbox)),
        #("call_id", json.string(call_id)),
        ..fields
      ],
    ),
  )
}

fn journal(
  hub: Context,
  turn: Turn,
  key: String,
  events: List(history.Event),
) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(hub.database, fn(_) { history.TryAgain })
    history.record_batch(
      tx,
      turn_id: turn.id,
      request_key: key,
      events:,
      replay: None,
    )
  }
  Nil
}
