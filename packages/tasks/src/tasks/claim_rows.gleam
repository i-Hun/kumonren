//// The claim row of an attempt: how it is read back and how it ends.
//// The caller holds the task lock.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import tasks/codec
import tasks/domain
import tasks/ports
import tasks/postgres as shared
import tasks/sql

/// How an attempt ended and what the owner did with that end.
pub type Claim {
  Claim(ending: Option(domain.Ending), answer: Option(domain.Answer))
}

/// A number that no claim has gives an attempt without an end.
pub fn read_claim(
  transaction: pog.Connection,
  task_id: String,
  claim_no: Int,
) -> Result(Claim, ports.StoreError) {
  use returned <- result.try(
    shared.query(sql.read_claim(transaction, task_id, claim_no)),
  )
  case returned.rows {
    [] -> Ok(Claim(ending: None, answer: None))
    [row] -> {
      let unknown = ports.StoreDefect(detail: "unknown claim")
      use ending <- result.try(
        codec.ending_from_text(
          row.outcome,
          row.block_reason,
          row.block_note,
          // A release keeps the code of its failure, which no ending reads.
          row.notice_code,
        )
        |> result.replace_error(unknown),
      )
      use answer <- result.map(case row.owner_answer {
        None -> Ok(None)
        Some(text) ->
          codec.answer_from_text(text)
          |> result.map(Some)
          |> result.replace_error(unknown)
      })
      Claim(ending:, answer:)
    }
    _ -> Error(ports.StoreDefect(detail: "expected at most one claim"))
  }
}

/// `reason` and `note` are empty unless the attempt blocked.
pub fn close_claim(
  transaction: pog.Connection,
  task_id: String,
  claim_no: Int,
  outcome: String,
  reason reason: String,
  note note: String,
  code code: String,
) -> Result(Nil, ports.StoreError) {
  shared.changed(sql.close_claim(
    transaction,
    task_id,
    claim_no,
    outcome,
    reason,
    note,
    code,
  ))
}

/// Close a lapsed claim under the task lock. The caller writes the returned
/// status or starts a new claim from it in this transaction.
pub fn expire(
  transaction: pog.Connection,
  task_id: String,
  current: domain.Current,
) -> Result(domain.Status, ports.StoreError) {
  use <- bool.guard(
    current.status != domain.Running || current.lease != domain.AfterLease,
    Ok(current.status),
  )
  use status <- result.try(
    shared.rule(domain.transition(
      current.status,
      domain.System,
      domain.LeaseExpired,
      domain.facts(current),
    )),
  )
  close_claim(transaction, task_id, current.claim_no, "expired", "", "", "")
  |> result.replace(status)
}
