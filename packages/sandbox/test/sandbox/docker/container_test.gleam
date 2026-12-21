//// What Docker is asked for. The limits themselves are checked on a running
//// sandbox by `deploy/compose/smoke.sh`.

import gleam/json
import gleam/option.{None, Some}
import gleam/string
import sandbox/docker/container.{Found, Settings}
import sandbox/domain.{type Specification, Limits, Specification}

const settings =
  Settings(
    image: "sandbox:1",
    network: "kumoren_sandbox",
    limits: Limits(memory_mb: 512, cpus: 1, processes: 64),
  )

fn personal() -> Specification {
  let assert Ok(name) = domain.name("a-1")
  Specification(name:, keeps_work: True, token: "t")
}

fn asked(specification: Specification) -> String {
  container.creation(settings, specification) |> json.to_string
}

pub fn sandbox_gets_no_rights_test() {
  let body = asked(personal())
  assert string.contains(body, "\"ReadonlyRootfs\":true")
  assert string.contains(body, "\"CapDrop\":[\"ALL\"]")
  assert string.contains(body, "no-new-privileges:true")
  assert string.contains(body, "\"User\":\"10001:10001\"")
  assert string.contains(body, "\"NetworkMode\":\"kumoren_sandbox\"")
  assert string.contains(body, "\"Memory\":536870912")
  assert string.contains(body, "\"PidsLimit\":64")
}

pub fn personal_sandbox_has_only_its_own_disk_test() {
  let body = asked(personal())
  assert string.contains(
    body,
    "\"Mounts\":[{\"Type\":\"volume\",\"Source\":\"kumoren-work-a-1\",\"Target\":\"/work\"}]",
  )
}

pub fn one_time_sandbox_has_no_disk_test() {
  let body = asked(Specification(..personal(), keeps_work: False))
  assert string.contains(body, "\"Mounts\":[]")
  assert string.contains(body, "\"/work\":\"rw,")
}

pub fn another_image_changes_the_fingerprint_test() {
  let fingerprint = container.fingerprint(_, personal())
  assert fingerprint(settings) == fingerprint(settings)
  assert fingerprint(settings)
    != fingerprint(Settings(..settings, image: "sandbox:2"))
}

pub fn sandbox_is_ready_only_when_healthy_test() {
  let state = fn(answer) {
    let assert Ok(found) = json.parse(answer, container.found())
    container.state(found)
  }
  assert state(
      "{\"State\":{\"Running\":true,\"Health\":{\"Status\":\"healthy\"}}}",
    )
    == domain.Running
  assert state(
      "{\"State\":{\"Running\":true,\"Health\":{\"Status\":\"starting\"}}}",
    )
    == domain.Starting
  assert state("{\"State\":{\"Running\":false}}") == domain.Absent
}

pub fn label_is_read_back_test() {
  assert json.parse(
      "{\"State\":{\"Running\":false},\"Config\":{\"Labels\":{\"kumoren.fingerprint\":\"f\"}}}",
      container.found(),
    )
    == Ok(Found(running: False, health: None, fingerprint: Some("f")))
}
