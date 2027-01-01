import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import session_machines as machines
import sessions
import sessions/forced_end/sql as forced
import sessions/lock_holder/sql as locks
import sessions/support
import storage

pub fn only_the_owner_can_choose_or_revoke_a_machine_test() -> Nil {
  use _, messages, db <- support.with_turns
  let owner = support.fresh("person")
  let session = support.fresh("chat")
  let _ = support.message(messages, session, "hello")
  let assert Ok(#(id, secret)) = machines.register(db, owner, "")
  assert machines.list(db, owner) == Ok([machines.Registered(id, "", None)])
  assert machines.list(db, "other") == Ok([])
  assert machines.claim(db, id) == Error(machines.Denied)
  assert machines.select(db, "other", session, id) == Error(machines.Denied)
  assert machines.revoke(db, "other", id) == Error(machines.Denied)
  assert machines.chosen(db, owner, session) == Ok(None)
  assert machines.select(db, owner, session, id) == Ok(Nil)
  assert machines.chosen(db, owner, session) == Ok(Some(id))
  assert machines.chosen(db, "other", session) == Ok(None)
  assert machines.select(db, owner, session, "") == Ok(Nil)
  assert machines.chosen(db, owner, session) == Ok(None)
  assert machines.select(db, owner, session, id) == Ok(Nil)
  assert machines.revoke(db, owner, id) == Ok(Nil)
  assert machines.claim(db, secret) == Error(machines.Denied)
  assert machines.chosen(db, owner, session) == Ok(None)
}

pub fn a_call_is_bound_once_even_across_selection_changes_and_connection_loss_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let session = support.fresh("chat")
  let turn = support.claimed_turn(turns, messages, session, "hello")
  let owner = support.fresh("owner")
  let assert Ok(#(id, secret)) = machines.register(db, owner, "")
  let assert Ok(#(other, second)) = machines.register(db, owner, "")
  let offer = fn(call) {
    machines.offer(db, owner, session, turn, 1, call, "pwd")
  }
  assert offer("a") == Error(machines.Denied)
  assert machines.select(db, owner, session, id) == Ok(Nil)
  let assert Ok(first) = offer("a")
  assert machines.claim(db, second) == Ok(None)
  let delivery = fn(id, call_id) {
    machines.Delivery(
      id:,
      command: "pwd",
      owner:,
      session_id: session,
      turn_id: turn,
      call_id:,
    )
  }
  let claims =
    support.at_once(list.repeat(fn() { machines.claim(db, secret) }, 5))
  assert list.count(claims, fn(c) { c == Ok(Some(delivery(first, "a"))) }) == 1
  assert list.count(claims, fn(c) { c == Ok(None) }) == 4
  assert machines.complete(db, second, first, "forged") == Error(machines.Stale)
  assert machines.complete(db, secret, first, "exit 0") == Ok(Nil)
  assert machines.complete(db, secret, first, "replace")
    == Error(machines.Stale)
  assert machines.poll(db, first) == Ok(Some("exit 0"))
  let assert Ok(unclaimed) = offer("b")
  let assert Ok(_) = forced.expire_machine(db, unclaimed)
  assert machines.claim(db, secret) == Ok(None)
  assert machines.poll(db, unclaimed) == Error(machines.Denied)
  let assert Ok(lost) = offer("c")
  assert machines.claim(db, secret) == Ok(Some(delivery(lost, "c")))
  let assert Ok(_) = forced.expire_machine(db, lost)
  assert machines.poll(db, lost) == Error(machines.Denied)
  assert machines.complete(db, secret, lost, "late") == Error(machines.Stale)
  assert machines.claim(db, secret) == Ok(None)
  let assert Ok(_) = offer("d")
  assert machines.select(db, owner, session, other) == Ok(Nil)
  assert offer("c") == Error(machines.Denied)
  assert machines.claim(db, second) == Ok(None)
  assert machines.select(db, owner, session, id) == Ok(Nil)
  assert machines.claim(db, secret) == Ok(None)
  let assert Ok(_) = offer("e")
  let assert Ok(_) = sessions.release_claim(db, turn, 1)
  assert machines.claim(db, secret) == Ok(None)
}

/// The credential is as good as before: the connector has to go on.
pub fn a_stop_makes_the_answer_stale_and_not_the_credential_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let session = support.fresh("chat")
  let turn = support.claimed_turn(turns, messages, session, "hello")
  let owner = support.fresh("owner")
  let assert Ok(#(id, secret)) = machines.register(db, owner, "")
  let assert Ok(Nil) = machines.select(db, owner, session, id)
  let assert Ok(first) = machines.offer(db, owner, session, turn, 1, "c", "pwd")
  let assert Ok(Some(_)) = machines.claim(db, secret)
  let assert Ok(_) =
    sessions.stop_turn(turns, session_id: session, turn_id: turn)
  assert machines.complete(db, secret, first, "exit 0") == Error(machines.Stale)
  assert machines.claim(db, secret) == Ok(None)
  assert machines.revoke(db, owner, id) == Ok(Nil)
  assert machines.complete(db, secret, first, "exit 0")
    == Error(machines.Denied)
}

pub fn a_revoke_that_holds_the_registration_beats_a_concurrent_claim_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let session = support.fresh("chat")
  let turn = support.claimed_turn(turns, messages, session, "hello")
  let assert Ok(#(id, secret)) = machines.register(db, "person", "")
  let assert Ok(Nil) = machines.select(db, "person", session, id)
  let assert Ok(_) = machines.offer(db, "person", session, turn, 1, "c", "pwd")
  let inbox = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(db, fn(e) { e })
    let assert Ok(Nil) = machines.revoke(tx, "person", id)
    process.spawn(fn() { process.send(inbox, machines.claim(db, secret)) })
    let blocked =
      list.any(list.repeat(Nil, 200), fn(_) {
        let assert Ok(waiting) = locks.waiting_on_us(tx)
        case waiting.rows {
          [] -> {
            process.sleep(5)
            False
          }
          _ -> True
        }
      })
    assert blocked
    Ok(Nil)
  }
  assert process.receive(inbox, 1000) == Ok(Error(machines.Denied))
}

/// Connectors ask all the time, mostly for nothing.
pub fn a_claim_without_work_waits_for_no_lock_test() -> Nil {
  use _, _, db <- support.with_turns
  let assert Ok(#(id, secret)) = machines.register(db, "person", "")
  assert machines.claim(db, secret) == Ok(None)
  let inbox = process.new_subject()
  let assert Error(storage.Unavailable) = {
    use tx <- storage.transaction(db, fn(e) { e })
    let assert Ok(Nil) = machines.revoke(tx, "person", id)
    process.spawn(fn() { process.send(inbox, machines.claim(db, secret)) })
    assert process.receive(inbox, 1000) == Ok(Ok(None))
    Error(storage.Unavailable)
  }
  assert machines.revoke(db, "person", id) == Ok(Nil)
}

pub fn a_machine_was_seen_when_it_asked_last_to_the_minute_test() -> Nil {
  use _, _, db <- support.with_turns
  let owner = support.fresh("owner")
  let assert Ok(#(id, secret)) = machines.register(db, owner, "Laptop")
  let seen = fn() {
    let assert Ok([machines.Registered(seen_at:, ..)]) =
      machines.list(db, owner)
    seen_at
  }
  assert seen() == None
  assert machines.claim(db, secret) == Ok(None)
  let first = seen()
  assert first != None
  // No write for each of the many requests.
  assert machines.claim(db, secret) == Ok(None)
  assert seen() == first
  let assert Ok(_) = forced.age_machine(db, id)
  let aged = seen()
  assert machines.claim(db, secret) == Ok(None)
  assert seen() != aged
  assert machines.revoke(db, owner, id) == Ok(Nil)
}
