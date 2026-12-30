import gleam/dict
import gleam/list
import hub/config
import hub/setting_lines
import secret_store

fn read(
  environment: List(#(String, String)),
  names: List(String),
) -> Result(List(String), config.ConfigError) {
  setting_lines.read(dict.from_list(environment), names)
}

pub fn each_name_is_a_line_in_its_order_test() -> Nil {
  assert read([#("A", "one"), #("B", "two")], ["B", "A"]) == Ok(["two", "one"])
}

pub fn a_value_that_is_no_line_is_refused_test() -> Nil {
  list.each(["two\nlines", "ends\n", "ends\r"], fn(value) {
    assert read([#("A", value)], ["A"]) == Error(config.Invalid("A"))
  })
  assert read([], ["A"]) == Error(config.Missing("A"))
}

/// Without a store any place that it reads would fail.
pub fn only_the_named_settings_are_read_from_the_store_test() -> Nil {
  let environment = [#("A", "one"), #("B", "vault:secret/data/kumonren/hub#b")]
  assert read(environment, ["A"]) == Ok(["one"])
}

const not_in_one = "has to be in one secret with the rest of its connection"

/// Two secrets can show the same text in two readings and be of two rotations,
/// so they are refused before the store is asked.
pub fn one_connection_in_two_secrets_is_refused_test() -> Nil {
  list.each(["KUMONREN_S3_", "KUMONREN_S3_OLD_"], fn(scope) {
    let environment = [
      #(scope <> "BUCKET", "vault:secret/data/kumonren/bucket#name"),
      #(scope <> "URL", "vault:secret/data/kumonren/endpoint#url"),
    ]
    assert read(environment, [scope <> "BUCKET", scope <> "URL"])
      == Error(
        config.NotRead(secret_store.NotRead(scope <> "BUCKET", not_in_one)),
      )
  })
}

/// One secret is asked for, and each scope has its own. Without an address of
/// the store that is where the reading stops.
pub fn a_connection_in_one_secret_is_asked_of_the_store_test() -> Nil {
  let environment = [
    #("KUMONREN_S3_ACCESS_KEY", "vault:secret/data/kumonren/s3#access"),
    #("KUMONREN_S3_SECRET_KEY", "vault:secret/data/kumonren/s3#secret"),
    #("KUMONREN_S3_OLD_SECRET_KEY", "vault:secret/data/kumonren/old#secret"),
  ]
  let assert Error(config.NotRead(secret_store.NotRead(_, why))) =
    read(environment, list.map(environment, fn(one) { one.0 }))
  assert why == "KUMONREN_VAULT_ADDR is not set"
}
