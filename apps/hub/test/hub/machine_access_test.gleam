import gleam/erlang/process
import gleam/http.{Post}
import gleam/json
import gleam/option.{None}
import hub/api_session_support as browser
import hub/company_people
import hub/context.{Context}
import hub/machine_api
import hub/operator
import hub/shut_out
import hub/sql
import hub/support
import pog
import session_machines as machines
import storage
import wisp/simulate

pub fn disable_ends_pending_delivery_and_outstanding_completion_test() -> Nil {
  use db <- support.with_database
  let #(context, ada, owner) = browser.company(support.hub(db, None), "Ada")
  support.drain(context)
  let text = support.fresh("message")
  let question =
    browser.message(ada, "chat", text) |> browser.with_key(ada.form_key)
  assert support.send(context, question).0 == 202
  let assert Ok(session) = context.conversations.find(owner, "chat")
  let assert Ok(#(id, secret)) = machines.register(db, owner, "")
  let assert Ok(#(_, other)) = machines.register(db, support.fresh("other"), "")
  let assert Ok(Nil) = machines.select(db, owner, session, id)
  let #(_, body) = support.claim_until(context, text, 10)
  let turn = support.text_of(body, "turn_id")
  let offer = fn(call) {
    machines.offer(db, owner, session, turn, 1, call, "pwd")
  }
  let assert Ok(delivered) = offer("first")
  let claim = fn() {
    support.send(
      context,
      support.post("/api/v1/machine/claim", secret, "claim", []),
    )
  }
  let assert #(200, answer) = claim()
  assert support.text_of(answer, "id") == delivered
  let assert Ok(pending) = offer("second")
  let assert Ok(_) = operator.run(db, operator.Disable(owner))
  let next = claim()
  let late =
    support.send(
      context,
      support.post("/api/v1/machine/complete", secret, "complete", [
        #("id", json.string(delivered)),
        #("result", json.string("exit 0")),
      ]),
    )
  assert #(next.0, late.0) == #(401, 401)
  assert machines.poll(db, pending) == Error(machines.Denied)
  assert machines.poll(db, delivered) == Error(machines.Denied)
  let assert Ok(_) = operator.run(db, operator.Enable(owner))
  assert machines.selected(db, owner, session) == Ok(False)
  assert machines.list(db, owner) == Ok([])
  assert machines.claim(db, other) == Ok(None)
}

fn blocked(tx: pog.Connection, worker: process.Pid, attempts: Int) -> Bool {
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows, process.is_alive(worker) {
    [], True if attempts > 0 -> {
      process.sleep(5)
      blocked(tx, worker, attempts - 1)
    }
    [], _ -> False
    _, _ -> True
  }
}

/// The browser was authenticated before disable began. Whichever transaction
/// gets there first, no usable credential may survive the shut-out.
fn race(disable_first: Bool) -> Nil {
  use db <- support.with_database
  use other <- support.with_database
  let context = support.hub(db, None)
  let owner = company_people.someone(db, "Ada")
  let register = fn(connection) {
    let request =
      simulate.request(Post, "/api/v1/machines")
      |> simulate.json_body(json.object([]))
    machine_api.register(
      request,
      Context(..context, database: connection),
      owner,
      [],
    ).status
  }
  let disable = fn(connection) {
    let assert Ok(_) = shut_out.disable(connection, owner.id)
    Nil
  }
  let result = process.new_subject()
  let assert Ok(waited) = {
    use tx <- storage.transaction(db, fn(error) { error })
    let worker = case disable_first {
      True -> {
        disable(tx)
        process.spawn(fn() { process.send(result, register(other)) })
      }
      False -> {
        let status = register(tx)
        process.spawn(fn() {
          disable(other)
          process.send(result, status)
        })
      }
    }
    Ok(blocked(tx, worker, 200))
  }
  let assert Ok(status) = process.receive(result, 3000)
  assert status
    == case disable_first {
      True -> 401
      False -> 201
    }
  assert machines.list(db, owner.id) == Ok([])
  assert waited
}

pub fn registration_waits_for_disable_and_refuses_the_request_test() -> Nil {
  race(True)
}

pub fn disable_waits_for_registration_and_revokes_it_test() -> Nil {
  race(False)
}
