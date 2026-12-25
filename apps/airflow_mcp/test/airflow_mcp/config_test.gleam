import airflow_mcp/airflow
import airflow_mcp/config.{Invalid, Missing}
import gleam/list
import gleam/option.{None}
import gleam/result

const whole = [
  #("AIRFLOW_VERSION", "3"),
  #("AIRFLOW_URL", "http://airflow:8080/data"),
  #("AIRFLOW_PUBLIC_URL", "https://company.test/data"),
  #("KUMONREN_PUBLIC_URL", "https://hub.test"),
  #("AIRFLOW_MCP_SECRET", "0123456789abcdef0123456789abcdef"),
]

fn read(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let settings =
    list.fold(changes, whole, fn(settings, change) {
      list.key_set(settings, change.0, change.1)
    })
  config.read(fn(name) { list.key_find(settings, name) |> option.from_result })
}

pub fn the_settings_of_an_installation_test() -> Nil {
  let assert Ok(config) = read([])
  assert config.version == airflow.Three
  assert config.base_path == "/data"
  assert config.login_path == "/auth/login/"
  assert #(config.bind, config.port) == #("127.0.0.1", 4200)
  let assert Ok(config) =
    read([#("AIRFLOW_VERSION", "2"), #("AIRFLOW_LOGIN_PATH", "/login/keycloak")])
  assert config.version == airflow.Two
  assert config.login_path == "/login/keycloak"
}

pub fn a_wrong_setting_is_named_test() -> Nil {
  let wrong = fn(name, value) { read([#(name, value)]) |> result.replace(Nil) }
  assert wrong("AIRFLOW_VERSION", "1") == Error(Invalid("AIRFLOW_VERSION"))
  assert wrong("AIRFLOW_URL", "airflow:8080") == Error(Invalid("AIRFLOW_URL"))
  assert wrong("AIRFLOW_PUBLIC_URL", "https://company.test/")
    == Error(Invalid("AIRFLOW_PUBLIC_URL"))
  assert wrong("KUMONREN_PUBLIC_URL", "https://hub.test?a=b")
    == Error(Invalid("KUMONREN_PUBLIC_URL"))
  assert wrong("AIRFLOW_LOGIN_PATH", "https://evil.test")
    == Error(Invalid("AIRFLOW_LOGIN_PATH"))
  assert wrong("AIRFLOW_MCP_SECRET", "short")
    == Error(Invalid("AIRFLOW_MCP_SECRET"))
  assert wrong("PORT", "none") == Error(Invalid("PORT"))
  assert config.read(fn(_) { None }) |> result.replace(Nil)
    == Error(Missing("AIRFLOW_VERSION"))
}
