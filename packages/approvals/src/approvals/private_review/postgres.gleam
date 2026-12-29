//// Sealed review payloads are separate from the public approval question.

import approvals/domain
import approvals/ports
import approvals/postgres as shared
import approvals/private_review/sql
import approvals/sql as request_sql
import gleam/option.{type Option, None, Some}
import gleam/result
import pog

pub fn keep(
  transaction: pog.Connection,
  id: String,
  digest: String,
  owner: String,
  sealed: BitArray,
  proof: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(shared.query(request_sql.lock_request(transaction, id)))
  use returned <- result.try(
    shared.private_query(sql.keep_private(
      transaction,
      id,
      digest,
      owner,
      sealed,
      domain.review_verifier(proof),
    )),
  )
  case returned.count {
    1 -> Ok(Nil)
    _ -> Error(ports.Refused(domain.ApprovalStale))
  }
}

pub fn read(
  database: pog.Connection,
  id: String,
  digest: String,
  owner: String,
  state: String,
) -> Result(Option(BitArray), ports.StoreError) {
  use returned <- result.try(
    shared.private_query(sql.read_private(database, id, digest, owner, state)),
  )
  case returned.rows {
    [] -> Ok(None)
    [row] -> Ok(Some(row.sealed))
    _ -> Error(ports.StoreDefect(detail: "expected at most one private review"))
  }
}

pub fn expire(database: pog.Connection) -> Result(Int, ports.StoreError) {
  use returned <- result.map(shared.private_query(sql.expire_private(database)))
  returned.count
}
