import gleam/dict
import launcher/config.{Config, Invalid, Missing}

const token = "0123456789abcdef0123456789abcdef"

fn read(changes: List(#(String, String))) {
  let values =
    dict.from_list([
      #("LAUNCHER_TOKEN", token),
      #("OPENSHELL_HOST", "openshell"),
      #("OPENSHELL_CERTIFICATES", "/keys"),
      #("SANDBOX_IMAGE", "sandbox:1"),
    ])
    |> dict.merge(dict.from_list(changes))
    |> dict.filter(fn(_, value) { value != "" })
  config.read(dict.get(values, _))
}

pub fn defaults_test() {
  assert read([])
    == Ok(Config(
      token:,
      openshell_host: "openshell",
      openshell_port: 8080,
      openshell_certificates: "/keys",
      image: "sandbox:1",
      memory_mb: 1024,
      cpus: 1,
      bind: "127.0.0.1",
      port: 4100,
    ))
}

pub fn every_problem_names_its_variable_test() {
  assert read([#("LAUNCHER_TOKEN", "")]) == Error(Missing("LAUNCHER_TOKEN"))
  assert read([#("LAUNCHER_TOKEN", "short")])
    == Error(Invalid("LAUNCHER_TOKEN"))
  assert read([#("OPENSHELL_CERTIFICATES", "")])
    == Error(Missing("OPENSHELL_CERTIFICATES"))
  assert read([#("SANDBOX_IMAGE", "")]) == Error(Missing("SANDBOX_IMAGE"))
  assert read([#("SANDBOX_MEMORY_MB", "0")])
    == Error(Invalid("SANDBOX_MEMORY_MB"))
  assert read([#("SANDBOX_CPUS", "two")]) == Error(Invalid("SANDBOX_CPUS"))
}
