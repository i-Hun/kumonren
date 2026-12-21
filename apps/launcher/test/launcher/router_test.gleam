import gleam/http.{type Method, Delete, Get, Put}
import gleam/json
import launcher/router.{Context}
import sandbox.{Started}
import wisp/simulate

const token = "0123456789abcdef0123456789abcdef"

fn call(method: Method, header: String, refusal) -> #(Int, String) {
  let context =
    Context(
      start: fn(name, keeps_work) {
        case keeps_work {
          True -> Ok(Started(address: "http://" <> name, token: "t"))
          False -> refusal
        }
      },
      stop: fn(_) { Ok(Nil) },
      state: fn(_) { Ok(sandbox.Absent) },
      token:,
    )
  let keeps_work = json.bool(refusal == Error(sandbox.InvalidName))
  let response =
    simulate.request(method, "/v1/sandboxes/a-1")
    |> simulate.header("authorization", header)
    |> simulate.json_body(json.object([#("keeps_work", keeps_work)]))
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}

const no_refusal = Error(sandbox.InvalidName)

pub fn start_returns_address_and_token_test() {
  assert call(Put, "Bearer " <> token, no_refusal)
    == #(200, "{\"address\":\"http://a-1\",\"token\":\"t\"}")
}

pub fn state_and_stop_test() {
  assert call(Get, "Bearer " <> token, no_refusal)
    == #(200, "{\"state\":\"absent\"}")
  assert call(Delete, "Bearer " <> token, no_refusal) == #(204, "")
}

pub fn wrong_token_is_refused_test() {
  assert call(Delete, "Bearer other", no_refusal)
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn details_of_docker_are_not_shown_test() {
  assert call(Put, "Bearer " <> token, Error(sandbox.Failed("socket path")))
    == #(500, "{\"error\":\"internal\"}")
  assert call(Put, "Bearer " <> token, Error(sandbox.TryAgain))
    == #(503, "{\"error\":\"try_again\"}")
}
