//// How many statements a request of an engine costs. PostgreSQL plans each of
//// them anew, so their number is what a busy installation pays for.

import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/api_caller
import hub/context.{Context}
import hub/statement_counter
import hub/support
import hub/turn_events/stream
import models
import wisp/simulate

const launcher = "launcher-0123456789abcdef0123456789abcdef"

fn slow_provider(parts: Int) -> models.Provider {
  models.provider(fn(request) {
    let assert Some(show) = request.show
    int.range(from: 0, to: parts, with: Nil, run: fn(_, _) {
      let assert Ok(Nil) = show("part")
      Nil
    })
    Ok(models.Answer(
      model: support.model,
      output: "synthetic output",
      input_tokens: 100,
      output_tokens: 10,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    ))
  })
}

pub fn a_request_of_an_engine_costs_no_more_statements_than_before_test() -> Nil {
  use database, heard <- statement_counter.with_database
  let context = support.hub(database, Some(slow_provider(8)))
  support.drain(context)
  let sandbox = support.fresh("sandbox")
  let context = support.in_sandbox(context, sandbox)
  let context = Context(..context, launcher_token: Some(launcher))
  let session = support.fresh("s")
  // Every session of a company has an owner.
  let assert Ok(_) = context.conversations.open("local", session, session)
  let turn = support.claimed(context, session)
  let cost = fn(action: String, key: String, body: List(#(String, Json))) -> Int {
    use <- count(heard)
    let assert #(200, _) =
      support.call(context, turn, turn.token, action, key, body)
    Nil
  }

  // A check of the authority to go on is four statements: the right of the
  // person, that the person is active, whether the conversation is a part of a
  // split, and whose key pays. Each is a fact of its own owner and may change
  // between two requests, so none is kept. It is what events and model-calls
  // cost more than before the authority was checked again. Here: the check, and
  // the claim.
  assert cost("renew", "r", []) == 5
  // The check, a second read of the split to find who is billed, the splits
  // this turn may have to settle, because it may split, then one transaction:
  // begin, the locked claim, the background splits of the turn, its messages
  // and commit.
  assert cost("steering", "s", []) == 11
  // The check, then begin, the locked claim, the journal of the turn, the look
  // for a repeat of the request, the insert, the progress of the turn and
  // commit.
  assert cost("events", "e-1", events(["hello"])) == 11
  // Each further event is one read and one write.
  assert cost("events", "e-2", events(["a", "b", "c"])) == 15
  // The check and the claim (5), the model chosen for the turn and the session
  // (2), and seven reads for sizing: the split, the latest summary, the count of
  // replies, a previous done turn, a reservation of this reply, the events of
  // the turn and the replies again. What asks a model also reads the providers of
  // the web UI (1): a key that was replaced must not be used again.
  assert cost("context", "c", [#("tools_bytes", json.int(10))]) == 15
  // Eight parts of the reply are 72 of them: each part is checked again (4),
  // because a right taken away must stop the reply in the middle, and written
  // in its own transaction (5). The request is also checked when it arrives,
  // before it is sent to the provider and after the answer.
  let shown = [
    #("show_text", json.bool(True)),
    ..support.model_body(support.model)
  ]
  // One waits for the disk after the settlement, outside of its transaction.
  // The key is checked for access and counted again at reservation, which asks
  // once more whose key pays. The model of the session is read first (2).
  // One read more finds the backups of the purpose.
  // Without backups, one read more asks whether a chain has sent or passed over
  // the request before, which would keep it with the chain.
  // One read asks whether the turn belongs to a conversation loop, whose own
  // spend limit applies. And one reads the providers of the web UI.
  assert cost("model-calls", "model-1", shown) == 130

  // The check and the claim, then scopes and list.
  assert cost("skills", "k", [#("action", json.string("list"))]) == 9
  // Check the claim before upload, then lock it again to keep the file.
  let file = [
    #("action", json.string("send")),
    #("name", json.string("a.txt")),
    #("content", json.string("aGVsbG8=")),
  ]
  assert cost("files", "f", file) == 16

  let id = int.to_string(int.random(1_000_000_000)) |> string.pad_start(32, "0")
  let launch = fn(path: String, fields: List(#(String, Json))) -> Int {
    use <- count(heard)
    let request =
      simulate.request(http.Post, "/internal/v1/sandbox-operations/" <> path)
      |> simulate.header("authorization", "Bearer " <> launcher)
      |> simulate.json_body(json.object(fields))
    assert support.send(context, request) == #(204, "")
  }
  let admitted =
    launch("admit", [
      #("operation_id", json.string(id)),
      #("turn_id", json.string(turn.id)),
      #("token", json.string(turn.token)),
      #("sandbox", json.string(sandbox)),
      #("action", json.string("command")),
    ])
  // One check serves the person, the split and the allowance (4), then the
  // hosts, the admission in one transaction and its entry.
  assert admitted == 10
  assert launch("finish", [#("operation_id", json.string(id))]) == 1

  let page = {
    use <- count(heard)
    let assert stream.Send(..) =
      stream.next(context, api_caller.TokenHolder, session, turn.id, 0)
    Nil
  }
  assert page == 5
}

fn events(texts: List(String)) -> List(#(String, Json)) {
  let said = fn(text: String) -> Json {
    json.object([#("kind", json.string("user")), #("text", json.string(text))])
  }
  [#("events", json.array(texts, said))]
}

fn count(heard: Subject(String), work: fn() -> Nil) -> Int {
  statement_counter.statements(heard, work) |> list.length
}
