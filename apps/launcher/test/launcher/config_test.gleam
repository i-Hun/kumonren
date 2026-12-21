import gleam/dict
import launcher/config.{Invalid, Missing}

const good = [
  #("LAUNCHER_TOKEN", "0123456789abcdef0123456789abcdef"),
  #("SANDBOX_SECRET", "fedcba9876543210fedcba9876543210"),
  #("DOCKER_ADDRESS", "http://127.0.0.1:2375"),
  #("SANDBOX_IMAGE", "sandbox:1"),
  #("SANDBOX_NETWORK", "sandbox"),
  #("SANDBOX_MEMORY_MB", "1024"),
  #("SANDBOX_CPUS", "2"),
  #("SANDBOX_PROCESSES", "256"),
]

fn read(change: fn(dict.Dict(String, String)) -> dict.Dict(String, String)) {
  let values = change(dict.from_list(good))
  config.read(dict.get(values, _))
}

pub fn limits_have_no_hidden_default_test() {
  assert read(dict.delete(_, "SANDBOX_MEMORY_MB"))
    == Error(Missing("SANDBOX_MEMORY_MB"))
  assert read(dict.insert(_, "SANDBOX_PROCESSES", "0"))
    == Error(Invalid("SANDBOX_PROCESSES"))
}

pub fn short_secret_is_refused_test() {
  assert read(dict.insert(_, "SANDBOX_SECRET", "secret"))
    == Error(Invalid("SANDBOX_SECRET"))
}

pub fn launcher_listens_only_locally_by_default_test() {
  let assert Ok(config) = read(fn(values) { values })
  assert config.bind == "127.0.0.1"
  assert config.port == 4100
}
