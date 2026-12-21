import gleam/dict
import hub/config.{Invalid, Missing}

fn read(values: List(#(String, String))) {
  let values = dict.from_list(values)
  config.read(dict.get(values, _))
}

const database = #("DATABASE_URL", "postgres://localhost/kumoren")

const token = #("KUMOREN_TOKEN", "0123456789abcdef0123456789abcdef")

pub fn hub_listens_only_locally_by_default_test() {
  let assert Ok(config) = read([database, token])
  assert config.bind == "127.0.0.1"
  assert config.port == 4000
}

pub fn there_is_no_default_token_test() {
  assert read([database]) == Error(Missing("KUMOREN_TOKEN"))
}

pub fn short_token_is_refused_test() {
  assert read([database, #("KUMOREN_TOKEN", "secret")])
    == Error(Invalid("KUMOREN_TOKEN"))
}

pub fn broken_port_is_refused_test() {
  assert read([database, token, #("PORT", "http")]) == Error(Invalid("PORT"))
}
