import engine/config
import gleam/dict

fn read(values: List(#(String, String))) {
  config.read(dict.get(dict.from_list(values), _))
}

const url = #("KUMOREN_HUB_URL", "http://hub:4000")

const token = #("KUMOREN_ENGINE_TOKEN", "synthetic")

pub fn both_settings_are_needed_test() {
  assert read([url, token]) == Ok(config.Config("http://hub:4000", "synthetic"))
  assert read([token]) == Error(config.Missing("KUMOREN_HUB_URL"))
  assert read([url]) == Error(config.Missing("KUMOREN_ENGINE_TOKEN"))
  assert read([#("KUMOREN_HUB_URL", "http://hub:4000/"), token])
    == Error(config.Invalid("KUMOREN_HUB_URL"))
}
