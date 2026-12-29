import gleam/list
import pog
import usage/database
import usage_requests

/// An erasure takes one transaction, so a run takes a part of what is due.
pub fn old_curations_go_in_batches_the_oldest_first_test() -> Nil {
  use db <- database.with_db
  let id = database.fresh("curation")
  let assert Ok(_) =
    pog.query(
      "insert into usage.model_operation
         (request_id, scope, purpose, source, model, created_at)
       select $1 || '-' || n, $1, 'curator', $1, 'm',
         now() - interval '5000 days' + n * interval '1 minute'
       from generate_series(1, 201) n",
    )
    |> pog.parameter(pog.text(id))
    |> pog.execute(db)
  let take = fn() { usage_requests.take_old_curations(db, 4990) }
  let assert Ok(first) = take()
  assert list.length(first) == 200
  assert !list.contains(first, id <> "-201")
  assert take() == Ok([id <> "-201"])
  assert take() == Ok([])
}
