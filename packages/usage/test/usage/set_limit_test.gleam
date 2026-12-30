import gleam/option.{Some}
import usage
import usage/database

pub fn invalid_limit_fields_are_named_even_when_the_pool_is_offline_test() -> Nil {
  let store = database.offline_store()
  let set = fn(account, period, limit_micro) {
    usage.set_limit(store, account:, period:, limit_micro:)
  }
  assert set("a b", "all", Some(500)) == Error(usage.Invalid(field: "account"))
  assert set("person/ann", "", Some(500))
    == Error(usage.Invalid(field: "period"))
  assert set("person/ann", "all", Some(-1))
    == Error(usage.Invalid(field: "limit_micro"))
}
