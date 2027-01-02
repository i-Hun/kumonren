//// A Docker that answers from a list, in order. It notes each request, and one
//// past the end of the list fails.

import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import sandbox/docker/api.{type Engine, Engine}
import sandbox/docker/driver
import sandbox/docker/manifest.{type Settings, Settings}
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver}

pub type Docker {
  Docker(asked: Subject(#(String, String)), engine: Engine)
}

pub fn docker(answers: List(#(Int, String))) -> Docker {
  let asked = process.new_subject()
  let left = process.new_subject()
  process.send(left, answers)
  let send = fn(request: api.Request) {
    let sent = option.unwrap(request.json, "")
    process.send(asked, #(request.method <> " " <> request.path, sent))
    case process.receive(left, 0) {
      Ok([#(status, body), ..rest]) -> {
        process.send(left, rest)
        Ok(#(status, bit_array.from_string(body)))
      }
      Ok([]) | Error(Nil) -> panic as "nothing more was to be asked"
    }
  }
  Docker(asked, Engine(name: "docker", send:))
}

/// The next request with the JSON that it had.
pub fn request(docker: Docker) -> #(String, String) {
  let assert Ok(request) = process.receive(docker.asked, 0)
  request
}

/// The requests so far, without their JSON and their query.
pub fn requests(docker: Docker) -> List(String) {
  case process.receive(docker.asked, 0) {
    Ok(#(line, _)) -> {
      let line = case string.split_once(line, "?") {
        Ok(#(path, _)) -> path
        Error(Nil) -> line
      }
      [line, ..requests(docker)]
    }
    Error(Nil) -> []
  }
}

pub fn settings() -> Settings {
  Settings(
    installation: "home",
    image: "kumonren-sandbox",
    memory_mb: 1024,
    cpus: 1,
    gate: "home-gate",
    gate_port: 4750,
    runtime: None,
  )
}

pub fn driver(docker: Docker) -> Driver {
  driver.driver(docker.engine, settings())
}

pub fn name(text: String) -> Name {
  let assert Ok(name) = domain.name(text)
  name
}

// Shortened answers of Docker 29.
pub const nothing = #(404, "{\"message\":\"No such object\"}")

pub const done = #(204, "")

pub fn container(status: String) -> #(Int, String) {
  let body =
    "{\"Id\":\"c1\",\"State\":{\"Status\":\""
    <> status
    <> "\",\"OOMKilled\":false,\"ExitCode\":0,\"StartedAt\":\"2027-01-02T05:49:45.5Z\",\"FinishedAt\":\"0001-01-01T00:00:00Z\"},\"Config\":{\"Labels\":{\"kumonren.dev/size\":\"large\"}}}"
  #(200, body)
}

pub const volume = #(200, "{\"Name\":\"home-sandbox-a\",\"Labels\":{}}")

/// The network of the third place with these containers in it.
pub fn network(members: List(String)) -> #(Int, String) {
  let body =
    json.object([
      #("Labels", json.object([#(manifest.place_label, json.string("3"))])),
      #(
        "Containers",
        json.object(
          list.map(members, fn(name) {
            #(name, json.object([#("Name", json.string(name))]))
          }),
        ),
      ),
    ])
  #(200, json.to_string(body))
}

/// A frame of an answer to a command.
pub fn frame(stream: Int, text: String) -> String {
  let size = string.code_unit_size(text)
  let assert Ok(head) = bit_array.to_string(<<stream, 0, 0, 0, size:size(32)>>)
  head <> text
}
