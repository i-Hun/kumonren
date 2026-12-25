import airflow.{Installation}
import gleam/http.{Get, Post}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import wisp
import wisp/simulate

fn servers() -> airflow.Servers {
  [
    Installation(
      name: "airflow",
      version: airflow.two,
      url: "http://airflow:8080",
      public_url: "https://airflow.test",
      login_path: "/login/",
    ),
    Installation(
      name: "sales",
      version: airflow.three,
      url: "http://sales:8080/data",
      public_url: "https://company.test/data",
      login_path: "/auth/login/",
    ),
  ]
  |> airflow.servers(
    callback: "https://hub.test/connections/callback/",
    secret: "0123456789abcdef0123456789abcdef",
  )
}

pub fn the_text_of_a_server_says_how_a_person_signs_in_test() -> Nil {
  let sign_in = fn(url) {
    airflow.sign_in(servers(), url) |> option.map(json.to_string)
  }
  assert sign_in("http://hub:4000/airflow/sales/mcp")
    == Some(
      "{\"authorization_endpoint\":\"https://company.test/data/kumonren/sales/authorize\",\"token_endpoint\":\"https://company.test/data/kumonren/sales/token\",\"client_id\":\"kumonren\",\"scope\":\"\"}",
    )
  assert sign_in("http://hub:4000/airflow/other/mcp") == None
  assert sign_in("https://gitlab.test/api/v4/mcp") == None
}

pub fn each_airflow_has_its_own_paths_test() -> Nil {
  let status = fn(method, path) {
    let response: wisp.Response =
      simulate.request(method, path) |> airflow.handle(servers())
    response.status
  }
  // They exist, and want more than an empty request.
  assert status(Get, "/kumonren/airflow/authorize") == 400
  assert status(Get, "/data/kumonren/sales/authorize") == 400
  assert status(Post, "/airflow/sales/mcp") == 415
  assert status(Get, "/airflow/sales/mcp") == 405
  assert status(Post, "/kumonren/airflow/authorize") == 405
  assert status(Get, "/kumonren/sales/authorize") == 404
  assert status(Get, "/data/kumonren/airflow/authorize") == 404
  assert status(Post, "/airflow/other/mcp") == 404
  assert status(Get, "/") == 404
}

pub fn a_sign_in_begins_at_the_airflow_of_the_person_test() -> Nil {
  let response =
    simulate.request(
      Get,
      "/data/kumonren/sales/authorize?response_type=code&client_id=kumonren&state=s&code_challenge_method=S256"
        <> "&code_challenge="
        <> string.repeat("a", 43)
        <> "&redirect_uri=https%3A%2F%2Fhub.test%2Fconnections%2Fcallback%2Fsales",
    )
    |> airflow.handle(servers())
  let assert [#("location", address), ..] = response.headers
  assert string.starts_with(
    address,
    "/data/auth/login/?next=%2Fdata%2Fkumonren",
  )
}
