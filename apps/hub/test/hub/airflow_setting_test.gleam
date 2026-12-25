import airflow
import gleam/http.{Get, Post}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/airflow_setting
import hub/company.{type Problem, Invalid, Missing, Served}
import wisp
import wisp/simulate

const two =
  "{\"name\":\"airflow\",\"version\":2,\"url\":\"http://airflow:8080\",\"publicUrl\":\"https://airflow.test\"}"

const three =
  "{\"name\":\"sales\",\"version\":3,\"url\":\"http://sales:8080/data\",\"publicUrl\":\"https://company.test/data\",\"loginPath\":\"/auth/login/keycloak\"}"

fn read(
  airflows: String,
  changed: List(#(String, String)),
) -> Result(airflow.Servers, Problem) {
  let settings =
    list.fold(
      changed,
      [
        #("KUMONREN_AIRFLOW", airflows),
        #("KUMONREN_MCP_SECRET", string.repeat("m", 32)),
        #("KUMONREN_PUBLIC_URL", "https://hub.test"),
      ],
      fn(settings, change) { list.key_set(settings, change.0, change.1) },
    )
  airflow_setting.read(fn(name) {
    list.key_find(settings, name) |> option.from_result
  })
}

fn status(servers: airflow.Servers, method: http.Method, path: String) -> Int {
  let response: wisp.Response =
    simulate.request(method, path) |> airflow.handle(servers)
  response.status
}

pub fn each_airflow_becomes_a_server_test() -> Nil {
  let assert Ok(servers) = read("[" <> two <> "," <> three <> "]", [])
  let assert Some(sign_in) =
    airflow.sign_in(servers, "http://hub:4000/airflow/sales/mcp")
  assert string.contains(
    json.to_string(sign_in),
    "\"https://company.test/data/kumonren/sales/authorize\"",
  )
  assert status(servers, Get, "/kumonren/airflow/authorize") == 400
  assert status(servers, Get, "/data/kumonren/sales/authorize") == 400
}

pub fn without_an_airflow_there_is_no_server_test() -> Nil {
  use nothing <- list.each(["", "[]"])
  let assert Ok(servers) = read(nothing, [#("KUMONREN_MCP_SECRET", "")])
  assert airflow.sign_in(servers, "http://hub:4000/airflow/airflow/mcp") == None
  assert status(servers, Post, "/airflow/airflow/mcp") == 404
}

pub fn a_wrong_setting_is_named_test() -> Nil {
  let name = "KUMONREN_AIRFLOW"
  let changed = fn(part, by) {
    read("[" <> string.replace(two, part, by) <> "]", [])
  }
  let assert Ok(_) = changed("", "")
  assert read(two, []) == Error(Invalid(name))
  assert read("[" <> two <> "," <> two <> "]", []) == Error(Invalid(name))
  assert changed(":2", ":1") == Error(Invalid(name))
  assert changed("\"airflow\"", "\"Air/flow\"") == Error(Invalid(name))
  assert changed("http://airflow:8080", "airflow:8080") == Error(Invalid(name))
  assert changed("airflow.test", "airflow.test/") == Error(Invalid(name))
  assert changed("}", ",\"loginPath\":\"https://evil.test\"}")
    == Error(Invalid(name))
  // The hub answers there itself.
  assert changed("airflow.test", "airflow.test/app") == Error(Served(name))
}

pub fn the_hub_must_be_able_to_keep_the_sessions_test() -> Nil {
  use name <- list.each(["KUMONREN_MCP_SECRET", "KUMONREN_PUBLIC_URL"])
  assert read("[" <> two <> "]", [#(name, "")]) == Error(Missing(name))
}
