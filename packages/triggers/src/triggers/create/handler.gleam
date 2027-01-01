//// Slice: a person makes a trigger.

import gleam/bool
import gleam/option.{type Option, None}
import gleam/result
import pog.{type Connection} as _
import triggers/create/postgres
import triggers/domain.{type Draft, type Invalid}
import triggers/starts.{type Calendar}

pub type NotCreated(failure) {
  Invalid(Invalid)
  TooMany
  NotStored(failure)
}

pub fn handle(
  transaction: Connection,
  calendar: Calendar(postgres.Failure),
  id id: String,
  person_id person_id: String,
  draft draft: Draft,
  now now: Int,
) -> Result(Bool, NotCreated(postgres.Failure)) {
  use #(draft, start) <- result.try(planned(calendar, draft, now:))
  use Nil <- result.try(
    postgres.lock_person(transaction, person_id) |> result.map_error(NotStored),
  )
  use count <- result.try(
    postgres.count(transaction, person_id, None) |> result.map_error(NotStored),
  )
  use <- bool.guard(count >= domain.per_person, Error(TooMany))
  postgres.add(transaction, id, person_id, draft, start, managed: False)
  |> result.map_error(NotStored)
}

/// The draft as it would be kept, and when it starts first.
pub fn planned(
  calendar: Calendar(failure),
  draft: Draft,
  now now: Int,
) -> Result(#(Draft, Option(domain.Start)), NotCreated(failure)) {
  use draft <- result.try(domain.checked(draft) |> result.map_error(Invalid))
  starts.first(calendar, draft.plan, after: now)
  |> result.map(fn(start) { #(draft, start) })
  |> result.map_error(fn(unplanned) {
    case unplanned {
      starts.Refused(invalid) -> Invalid(invalid)
      starts.ClockFailed(failure) -> NotStored(failure)
    }
  })
}
