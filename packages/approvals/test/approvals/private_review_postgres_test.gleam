//// The private review gate uses inert sealed bytes in PostgreSQL.

import approvals
import approvals/database
import gleam/option.{None, Some}
import pog
import storage

const proof = "opaque-review-proof"

const owner = "ann"

const sealed = <<0, 1, 2>>

pub fn a_private_yes_requires_the_review_proof_test() -> Nil {
  use database <- database.with_db
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = ask(database, id, turn)
  let store = approvals.postgres(database)
  assert approvals.private_review(database, id, digest, owner)
    == Ok(Some(sealed))
  assert approvals.private_review(database, id, digest, "eve") == Ok(None)
  assert approvals.private_review(database, id, digest <> "0", owner)
    == Ok(None)
  assert database.decide(store, id, owner, digest, approvals.Approve)
    == Error(approvals.ApprovalStale)
  assert reviewed(database, id, digest, "bad-proof")
    == Error(approvals.ApprovalStale)
  assert reviewed(database, id, digest, proof) == Ok(approvals.Done)
  assert reviewed(database, id, digest, proof) == Ok(approvals.Repeated)
  assert approvals.private_review(database, id, digest, owner) == Ok(None)
  assert approvals.private_for_send(database, id, digest, owner)
    == Ok(Some(sealed))
  assert database.use_it(store, id, turn) == Ok(Nil)
  assert approvals.private_for_send(database, id, digest, owner) == Ok(None)
  assert database.decide(store, id, owner, digest, approvals.Approve)
    == Error(approvals.AlreadyUsed)
}

pub fn a_private_no_does_not_require_the_review_proof_test() -> Nil {
  use database <- database.with_db
  let id = database.fresh("r")
  let digest = ask(database, id, database.fresh("t"))
  let store = approvals.postgres(database)
  assert database.decide(store, id, owner, digest, approvals.Deny)
    == Ok(approvals.Done)
  assert database.decide(store, id, owner, digest, approvals.Deny)
    == Ok(approvals.Repeated)
  assert reviewed(database, id, digest, proof)
    == Error(approvals.AlreadyDecided)
}

pub fn expiration_scrubs_proof_but_preserves_the_private_gate_test() -> Nil {
  use database <- database.with_db
  let id = database.fresh("r")
  let digest = ask(database, id, database.fresh("t"))
  database.expire(database, id)
  assert approvals.private_review(database, id, digest, owner) == Ok(None)
  assert reviewed(database, id, digest, proof) == Error(approvals.Expired)
  let assert Ok(removed) = approvals.expire_private(database)
  assert removed > 0
  assert reviewed(database, id, digest, proof) == Error(approvals.Expired)
  let store = approvals.postgres(database)
  assert database.decide(store, id, owner, digest, approvals.Approve)
    == Error(approvals.Expired)
}

fn ask(database: pog.Connection, id: String, turn: String) -> String {
  let assert Ok(digest) =
    storage.transaction(database, on_failure:, run: fn(tx) {
      let assert Ok(approvals.Waiting(action_digest:)) =
        approvals.request(
          approvals.requesting(tx),
          mode: approvals.AlwaysAsk,
          request_id: id,
          turn_id: turn,
          tool: "mail.send",
          arguments: database.arguments,
          approvers: [owner],
          ttl_seconds: 600,
        )
      let assert Ok(Nil) =
        approvals.keep_private(tx, id, action_digest, owner, sealed, proof)
      Ok(action_digest)
    })
  digest
}

fn reviewed(
  database: pog.Connection,
  id: String,
  digest: String,
  proof: String,
) -> Result(approvals.Outcome, approvals.Refusal) {
  storage.transaction(database, on_failure:, run: fn(tx) {
    approvals.decide_reviewed_in(tx, id, owner, digest, proof)
  })
}

fn on_failure(_failure: storage.Failure) -> approvals.Refusal {
  approvals.Failed("private review test transaction failed")
}
