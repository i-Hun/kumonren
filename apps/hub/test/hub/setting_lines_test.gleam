import gleam/dict
import gleam/list
import hub/config
import hub/setting_lines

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
