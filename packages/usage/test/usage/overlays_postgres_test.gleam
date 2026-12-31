import audit
import gleam/dict
import gleam/option.{None, Some}
import pog
import usage
import usage/action_log
import usage/database

const period = "all"

pub fn adding_admission_keeps_the_limit_transaction_test() -> Nil {
  use database <- database.with_db
  overlays_compose(database, admission_last: True)
}

pub fn adding_limits_keeps_the_admission_transaction_test() -> Nil {
  use database <- database.with_db
  overlays_compose(database, admission_last: False)
}

fn overlays_compose(
  database: pog.Connection,
  admission_last admission_last: Bool,
) -> Nil {
  let base = usage.by_operator(database)
  let account = database.fresh("a")
  let another_budget = database.fresh("a")
  let key = database.fresh("key/k")
  let turn = database.fresh("t")
  let sender = database.fresh("sender")
  let reserved = database.fresh("r")
  let sent = database.fresh("r")
  let admitted = database.fresh("r")
  assert usage.set_budget(base, account:, period:, limit_micro: 1000) == Ok(Nil)
  assert database.reserve(base, reserved, turn, account, period, 100, 1000)
    == Ok(usage.Done)
  assert database.reserve(base, sent, turn, account, period, 100, 1000)
    == Ok(usage.Done)
  assert database.mark_sent(base, sent) == Ok(Nil)

  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(limit_transaction) {
      let assert Error(pog.TransactionRolledBack(Nil)) =
        pog.transaction(database, fn(admission_transaction) {
          let admission = usage.admission_in(
            _,
            admission_transaction,
            Some(#(sender, fn(_, _) { Ok(#(0, 0)) })),
          )
          let limits = usage.limits_in(_, limit_transaction)
          let store = case admission_last {
            True -> base |> limits |> admission
            False -> base |> admission |> limits
          }

          assert usage.set_budget(
              store,
              account: another_budget,
              period:,
              limit_micro: 500,
            )
            == Ok(Nil)
          assert database.release(store, reserved) == Ok(usage.Done)
          assert database.settle(store, sent, 60) == Ok(usage.Done)

          assert usage.set_limit(
              store,
              account: key,
              period:,
              limit_micro: Some(1),
            )
            == Ok(Nil)
          assert usage.used(limit_transaction, [key], period)
            == Ok([#(key, 1, 0)])
          assert action_log.who(limit_transaction, key) == []
          assert usage.used(admission_transaction, [key], period) == Ok([])

          let billed_turn = database.fresh("billed")
          assert database.reserve(
              store,
              admitted,
              billed_turn,
              account,
              period,
              100,
              1000,
            )
            == Ok(usage.Done)
          assert database.mark_sent(store, admitted) == Ok(Nil)
          let assert Ok([_, marked]) =
            audit.events(admission_transaction, billed_turn)
          assert marked.event.kind == "usage.sent"
          assert dict.get(marked.event.facts, "sender_turn")
            == Ok(audit.Code(sender))
          assert usage.sent_age_ms(store, request_id: admitted)
            == Error(usage.UnknownRequest)
          Error(Nil)
        })
      Error(Nil)
    })

  assert usage.has_reservation(database, admitted) == Ok(False)
  assert usage.used(database, [key], period) == Ok([])
  assert database.budget(database, another_budget, period)
    == Some(usage.Budget(500, 0, 0))
  assert database.release(base, reserved) == Ok(usage.Repeated)
  assert database.settle(base, sent, 60) == Ok(usage.Repeated)
  assert action_log.who(database, sent)
    == [#("request.settled", audit.Installation, None, audit.Done)]
}

pub fn headroom_can_refuse_new_reservations_but_not_a_replay_test() -> Nil {
  use database <- database.with_db
  let base = usage.postgres(database)
  let account = database.fresh("a")
  let prior = database.fresh("r")
  let fresh = database.fresh("r")
  let prior_turn = database.fresh("t")
  let fresh_turn = database.fresh("t")
  let sender = database.fresh("sender")
  assert usage.set_budget(base, account:, period:, limit_micro: 1000) == Ok(Nil)
  assert database.reserve(base, prior, prior_turn, account, period, 100, 100)
    == Ok(usage.Done)

  assert pog.transaction(database, fn(transaction) {
      let store =
        usage.admission_in(
          base,
          transaction,
          Some(#(sender, fn(_, _) { Ok(#(1, 0)) })),
        )
      assert database.reserve(
          store,
          prior,
          prior_turn,
          account,
          period,
          100,
          100,
        )
        == Ok(usage.Repeated)
      database.reserve(store, fresh, fresh_turn, account, period, 100, 100)
    })
    == Error(pog.TransactionRolledBack(usage.TurnLimitReached))
  assert usage.has_reservation(database, fresh) == Ok(False)
}
