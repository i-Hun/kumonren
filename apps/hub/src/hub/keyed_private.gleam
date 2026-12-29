//// A pending JSON body and its review proof are sealed together. The public
//// question carries only its metadata; neither the sandbox receipt nor the
//// approval activity contains the body.

import approvals
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/option
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/keyed_get.{type Failure, Denied, NeedsHuman, Unavailable}
import hub/person_answers
import mcp_hub
import pog
import rights

const body_limit = 65_536

pub opaque type Pending {
  Pending(vault: mcp_hub.Vault, body: String)
}

pub fn prepare(context: Context, body: String) -> Result(Pending, Failure) {
  use <- bool.guard(string.code_unit_size(body) > body_limit, Error(NeedsHuman))
  use vault <- result.map(option.to_result(context.review_vault, NeedsHuman))
  Pending(vault, body)
}

pub fn keep(
  tx: pog.Connection,
  question: String,
  digest: String,
  owner: String,
  pending: Pending,
) -> Result(Nil, Failure) {
  let proof = crypto.strong_random_bytes(32) |> bit_array.base16_encode
  use sealed <- result.try(
    mcp_hub.seal_private(
      pending.vault,
      owner,
      binding(question, digest),
      proof <> "\n" <> pending.body,
    )
    |> result.replace_error(Unavailable),
  )
  approvals.keep_private(tx, question, digest, owner, sealed, proof)
  |> result.replace_error(Unavailable)
}

pub type Review {
  Review(proof: String, body: String)
}

pub fn review(
  context: Context,
  question: approvals.Question,
  owner: String,
) -> Result(Review, approvals.Refusal) {
  read_review(context, context.database, question, owner)
}

/// Confirm that the current vault can still open an unused review. The
/// settlement transaction checks the stored proof and writes the actual answer.
pub fn check_approval(
  context: Context,
  tx: pog.Connection,
  question: approvals.Question,
  session_id: String,
  person: String,
  digest: String,
) -> Result(Nil, approvals.Refusal) {
  use owner <- result.try(
    rights.session_owner(rights.in_transaction(tx), session_id:)
    |> person_answers.or_local
    |> result.replace_error(approvals.TryAgain),
  )
  use <- bool.guard(owner != person, Error(approvals.NotAnApprover))
  // A repeat or stale answer must still be checked by the approval store.
  use <- bool.guard(
    question.state != approvals.Open || digest != question.action_digest,
    Ok(Nil),
  )
  read_review(context, tx, question, owner) |> result.replace(Nil)
}

fn read_review(
  context: Context,
  database: pog.Connection,
  question: approvals.Question,
  owner: String,
) -> Result(Review, approvals.Refusal) {
  use sealed <- result.try(approvals.private_review(
    database,
    question.request_id,
    question.action_digest,
    owner,
  ))
  use sealed <- result.try(option.to_result(sealed, approvals.UnknownRequest))
  open(context, question, owner, sealed)
  |> result.replace_error(approvals.TryAgain)
}

pub fn for_send(
  tx: pog.Connection,
  context: Context,
  question: approvals.Question,
  owner: String,
) -> Result(String, Failure) {
  use sealed <- result.try(
    approvals.private_for_send(
      tx,
      question.request_id,
      question.action_digest,
      owner,
    )
    |> result.replace_error(Unavailable),
  )
  use sealed <- result.try(option.to_result(sealed, Denied))
  use review <- result.map(open(context, question, owner, sealed))
  review.body
}

fn open(
  context: Context,
  question: approvals.Question,
  owner: String,
  sealed: BitArray,
) -> Result(Review, Failure) {
  use vault <- result.try(option.to_result(context.review_vault, Unavailable))
  use text <- result.try(
    mcp_hub.open_private(
      vault,
      owner,
      binding(question.request_id, question.action_digest),
      sealed,
    )
    |> result.replace_error(Unavailable),
  )
  use #(proof, body) <- result.map(
    string.split_once(text, "\n") |> result.replace_error(Unavailable),
  )
  Review(proof, body)
}

fn binding(question: String, digest: String) -> String {
  question <> "\n" <> digest
}
