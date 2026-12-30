import usage
import usage/database

pub fn invalid_budget_fields_are_named_even_when_the_pool_is_offline_test() -> Nil {
  let store = database.offline_store()
  let set = fn(account, period, limit_micro) {
    usage.set_budget(store, account:, period:, limit_micro:)
  }
  assert set("", "2026-12", 500) == Error(usage.Invalid(field: "account"))
  assert set("a b", "2026-12", 500) == Error(usage.Invalid(field: "account"))
  assert set("a-1", "", 500) == Error(usage.Invalid(field: "period"))
  assert set("a-1", "2026-12", -1) == Error(usage.Invalid(field: "limit_micro"))
}
