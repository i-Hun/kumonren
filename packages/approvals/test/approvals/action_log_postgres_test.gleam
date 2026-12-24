//// Each step of a question is in the action log, with who took it.

import approvals
import approvals/action_log
import approvals/db
import audit
import gleam/option.{None, Some}

pub fn an_approval_names_who_asked_and_who_answered_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  let assert Ok(_) = db.decide(store, id, "ann", digest, approvals.Approve)
  let assert Ok(Nil) = db.use_it(store, id, turn)
  assert action_log.who(db, id)
    == [
      // Two may answer, so the question is on behalf of neither.
      #("approval.requested", audit.Engine, None, audit.Done),
      #("approval.approved", audit.Person("ann"), Some("ann"), audit.Allowed),
      #("approval.used", audit.Engine, Some("ann"), audit.Done),
    ]
}

pub fn a_no_and_a_withdrawn_question_are_recorded_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let denied = db.fresh("r")
  let digest = db.ask(store, denied, db.fresh("t"))
  let assert Ok(_) = db.decide(store, denied, "bob", digest, approvals.Deny)
  assert action_log.who(db, denied)
    == [
      #("approval.requested", audit.Engine, None, audit.Done),
      #("approval.denied", audit.Person("bob"), Some("bob"), audit.Denied),
    ]

  let cancelled = db.fresh("r")
  let turn = db.fresh("t")
  let assert Ok(_) =
    approvals.request(
      store,
      mode: approvals.AlwaysAsk,
      request_id: cancelled,
      turn_id: turn,
      tool: "mail.send",
      arguments: db.arguments,
      approvers: ["ann"],
      ttl_seconds: 600,
    )
  let assert Ok(_) =
    approvals.cancel(store, request_id: cancelled, turn_id: turn)
  assert action_log.who(db, cancelled)
    == [
      #("approval.requested", audit.Engine, Some("ann"), audit.Done),
      #("approval.cancelled", audit.Engine, Some("ann"), audit.Done),
    ]
}
