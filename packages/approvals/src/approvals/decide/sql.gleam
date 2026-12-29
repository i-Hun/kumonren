//// This module contains the code to run the sql queries defined in
//// `./src/approvals/decide/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The rules decided already; the state here only protects the row from a
/// defect in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn decide_request(
  db: pog.Connection,
  request_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the state here only protects the row from a
-- defect in them.
update approvals.request
set state = $2, decided_by = $3, decided_at = clock_timestamp()
where request_id = $1 and state = 'open';
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `review_verifier` query
/// defined in `./src/approvals/decide/sql/review_verifier.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReviewVerifierRow {
  ReviewVerifierRow(proof_verifier: BitArray)
}

/// Runs the `review_verifier` query
/// defined in `./src/approvals/decide/sql/review_verifier.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn review_verifier(
  db: pog.Connection,
  request_id: String,
  action_digest: String,
  arg_3: String,
) -> Result(pog.Returned(ReviewVerifierRow), pog.QueryError) {
  let decoder = {
    use proof_verifier <- decode.field(0, decode.bit_array)
    decode.success(ReviewVerifierRow(proof_verifier:))
  }

  "select proof_verifier from approvals.private_pending
where request_id = $1 and action_digest = $2 and owner_id = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(action_digest))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
