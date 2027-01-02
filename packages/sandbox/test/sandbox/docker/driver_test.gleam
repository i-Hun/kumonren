//// What the driver asks Docker for, and in which order.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import sandbox/docker/engine
import sandbox/domain.{Asked}
import sandbox/ports

const no_choice = Asked(None, None)

const done = engine.done

const nothing = engine.nothing

const volume = engine.volume

pub fn states_come_from_the_container_and_the_disk_test() -> Nil {
  let none_left = #(200, "[]")
  use #(answers, state) <- list.each([
    #([engine.container("running")], domain.Running),
    #([engine.container("removing")], domain.Changing),
    #([engine.container("exited")], domain.Broken),
    // A start makes what is missing.
    #([engine.container("created")], domain.Stopped),
    #([nothing, volume], domain.Stopped),
    #([nothing, nothing, none_left], domain.Absent),
  ])
  let docker = engine.docker(answers)
  assert engine.driver(docker).state(engine.name("a")) == Ok(state)
}

pub fn a_start_makes_disk_network_and_container_test() -> Nil {
  let docker =
    engine.docker([
      nothing,
      #(200, "[]"),
      #(201, "{}"),
      nothing,
      #(201, "{}"),
      engine.network([]),
      #(200, ""),
      #(201, "{}"),
      done,
    ])
  assert engine.driver(docker).create(engine.name("a"), None, no_choice)
    == Ok(Nil)
  assert engine.requests(docker)
    == [
      "get /volumes/home-sandbox-a",
      "get /containers/json",
      "post /volumes/create",
      "get /networks/home-sandbox-a",
      "post /networks/create",
      "get /networks/home-sandbox-a",
      "post /networks/home-sandbox-a/connect",
      "post /containers/create",
      "post /containers/home-sandbox-a/start",
    ]
}

/// The bridge of the network would else have an address of this computer, and
/// with it every program that listens there.
pub fn no_network_without_the_closed_way_to_the_computer_test() -> Nil {
  let docker =
    engine.docker([
      volume,
      nothing,
      #(400, "{\"message\":\"unknown gateway mode isolated\"}"),
    ])
  assert engine.driver(docker).start(engine.name("a"), no_choice)
    == Error(ports.Refused("Docker 400: unknown gateway mode isolated"))
}

pub fn another_place_is_tried_when_one_is_taken_test() -> Nil {
  let taken = #(403, "{\"message\":\"Pool overlaps with other one\"}")
  let docker =
    engine.docker([
      volume,
      nothing,
      taken,
      nothing,
      #(201, "{}"),
      engine.network(["home-gate"]),
      #(409, "{}"),
      #(304, ""),
    ])
  assert engine.driver(docker).start(engine.name("a"), no_choice) == Ok(Nil)
  let always = list.repeat([nothing, taken], 6) |> list.flatten
  let docker = engine.docker([volume, ..always])
  assert engine.driver(docker).start(engine.name("a"), no_choice)
    == Error(ports.Refused("Docker 403: Pool overlaps with other one"))
}

/// The container would keep the lost network, and every later start would fail.
pub fn a_start_that_met_a_stop_leaves_no_container_test() -> Nil {
  let docker =
    engine.docker([
      volume,
      engine.network(["home-gate"]),
      #(201, "{}"),
      #(404, "{\"message\":\"network not found\"}"),
      done,
    ])
  assert engine.driver(docker).start(engine.name("a"), no_choice)
    == Error(ports.NotRunning)
  assert list.last(engine.requests(docker))
    == Ok("delete /containers/home-sandbox-a")
}

pub fn a_stop_keeps_the_disk_test() -> Nil {
  let docker = engine.docker([done, #(200, ""), done])
  assert engine.driver(docker).stop(engine.name("a")) == Ok(Nil)
  let assert #("delete /containers/home-sandbox-a?force=true&v=true", _) =
    engine.request(docker)
  let assert #("post /networks/home-sandbox-a/disconnect", sent) =
    engine.request(docker)
  assert string.contains(sent, "\"home-gate\"")
  assert engine.requests(docker) == ["delete /networks/home-sandbox-a"]
}

pub fn a_disk_that_is_still_in_use_is_told_test() -> Nil {
  let in_use = #(409, "{\"message\":\"volume is in use\"}")
  let docker =
    engine.docker([nothing, nothing, nothing, volume, #(200, "[]"), in_use])
  assert engine.driver(docker).remove(engine.name("a"))
    == Error(ports.Unavailable("Docker: volume is in use"))
}

const earlier =
  "[{\"Id\":\"s1\",\"Mounts\":[{\"Name\":\"openshell-control-7\",\"Destination\":\"/.openshell/channel\"}]},{\"Id\":\"b1\",\"Mounts\":[{\"Name\":\"openshell-workspace-7\",\"Destination\":\"/sandbox\"}]}]"

/// The files of release 0.2.0 stay where they are. Its containers end before
/// another sandbox writes to the disk, and ours notes where the files are, since
/// only these containers say it otherwise.
pub fn the_disk_of_an_earlier_release_is_mounted_test() -> Nil {
  let docker =
    engine.docker([
      nothing,
      #(200, earlier),
      done,
      #(304, ""),
      #(201, "{}"),
      engine.network(["home-gate"]),
      #(201, "{}"),
      done,
    ])
  assert engine.driver(docker).start(
      engine.name("a-name-of-more-than-19-characters"),
      no_choice,
    )
    == Ok(Nil)
  let _ = engine.request(docker)
  let #(query, _) = engine.request(docker)
  assert string.contains(query, "h-")
  let assert #("post /containers/s1/stop?t=1", _) = engine.request(docker)
  let assert #("post /containers/b1/stop?t=1", _) = engine.request(docker)
  let assert #("post /volumes/create", sent) = engine.request(docker)
  assert string.contains(
    sent,
    "\"kumonren.dev/disk\":\"openshell-workspace-7\"",
  )
  let _ = engine.request(docker)
  let #(_, sent) = engine.request(docker)
  assert string.contains(sent, "\"Source\":\"openshell-workspace-7\"")
}

const noted =
  "{\"Name\":\"home-sandbox-a\",\"Labels\":{\"kumonren.dev/disk\":\"openshell-workspace-7\"}}"

/// Whoever returned to release 0.2.0 and came back has its containers again.
pub fn no_start_shares_a_disk_with_an_earlier_release_test() -> Nil {
  let docker =
    engine.docker([
      #(200, noted),
      #(200, earlier),
      done,
      done,
      engine.network(["home-gate"]),
      #(201, "{}"),
      done,
    ])
  assert engine.driver(docker).start(engine.name("a"), no_choice) == Ok(Nil)
  let assert [_, _, stop, other_stop, _, create, _] = engine.requests(docker)
  assert #(stop, other_stop)
    == #("post /containers/s1/stop", "post /containers/b1/stop")
  assert string.starts_with(create, "post /containers/create")
}

pub fn it_is_removed_with_the_sandbox_test() -> Nil {
  let docker =
    engine.docker([
      done,
      nothing,
      done,
      #(200, noted),
      #(200, earlier),
      done,
      done,
      done,
      done,
    ])
  assert engine.driver(docker).remove(engine.name("a")) == Ok(Nil)
  assert list.drop(engine.requests(docker), 5)
    == [
      "delete /containers/s1",
      "delete /containers/b1",
      "delete /volumes/openshell-workspace-7",
      "delete /volumes/home-sandbox-a",
    ]
}

/// Whoever updates the proxy makes its container anew, and that one is in no
/// network of a sandbox.
pub fn a_new_proxy_gets_its_place_before_a_command_test() -> Nil {
  let docker = engine.docker([engine.network(["a"]), #(200, "")])
  assert engine.driver(docker).refresh(engine.name("a"), None)
    == Ok(ports.HostsInForce)
  let _ = engine.request(docker)
  let assert #("post /networks/home-sandbox-a/connect", sent) =
    engine.request(docker)
  assert string.contains(sent, "\"10.213.0.26\"")
  let docker = engine.docker([engine.network(["a", "home-gate"])])
  assert engine.driver(docker).refresh(engine.name("a"), None)
    == Ok(ports.HostsInForce)
}

pub fn a_command_comes_back_from_its_frames_test() -> Nil {
  let assert Ok(command) = domain.command(text: "echo 'a\nb'", seconds: 5)
  let printed =
    engine.frame(1, "a\n")
    <> engine.frame(2, "noise")
    <> engine.frame(1, "b\n\n3 0 0")
  let docker = engine.docker([#(201, "{\"Id\":\"e1\"}"), #(200, printed)])
  assert engine.driver(docker).run(engine.name("a"), command)
    == Ok(domain.Output("a\nb\n", 3, domain.Exited, domain.Whole))
  let assert #("post /containers/home-sandbox-a/exec", sent) =
    engine.request(docker)
  assert string.contains(
    sent,
    json.to_string(json.array(
      ["/usr/local/bin/run-command.sh", "5", "200000", "echo 'a\nb'"],
      json.string,
    )),
  )
}

pub fn a_command_without_an_end_is_lost_test() -> Nil {
  let assert Ok(command) = domain.command(text: "true", seconds: 5)
  let lost = Error(ports.Unavailable("the command ended without a result"))
  let not_running = #(409, "{\"message\":\"container is not running\"}")
  use #(answers, outcome) <- list.each([
    #([#(201, "{\"Id\":\"e1\"}"), #(200, engine.frame(1, "a"))], lost),
    #([#(201, "{\"Id\":\"e1\"}"), #(200, "\u{0001}\u{0000}")], lost),
    #([#(201, "{\"Id\":\"e1\"}"), not_running], Error(ports.NotRunning)),
    #([not_running], Error(ports.NotRunning)),
    #([nothing], Error(ports.NotRunning)),
  ])
  let driver = engine.driver(engine.docker(answers))
  assert driver.run(engine.name("a"), command) == outcome
}

fn listed(name: String, state: String, address: String) -> String {
  "{\"Labels\":{\"kumonren.dev/sandbox\":\""
  <> name
  <> "\"},\"State\":\""
  <> state
  <> "\",\"NetworkSettings\":{\"Networks\":{\"n\":{\"IPAddress\":\""
  <> address
  <> "\"}}}}"
}

pub fn the_caller_is_the_sandbox_with_this_address_test() -> Nil {
  let all =
    "["
    <> listed("a", "running", "10.213.0.3")
    <> ","
    <> listed("b", "exited", "")
    <> ","
    <> listed("c", "created", "")
    <> "]"
  use #(address, name) <- list.each([
    #("10.213.0.3", Some(engine.name("a"))),
    #("10.213.0.11", None),
    // What the proxy has for a caller that is gone.
    #("", None),
  ])
  let driver = engine.driver(engine.docker([#(200, all)]))
  assert driver.at(address) == Ok(name)
  let driver = engine.driver(engine.docker([#(200, all)]))
  assert driver.awake() == Ok([engine.name("a"), engine.name("b")])
}

pub fn only_a_running_container_was_made_with_something_test() -> Nil {
  use #(status, made) <- list.each([
    #("running", Some(domain.Made(None, Some("large")))),
    #("exited", None),
    #("created", None),
  ])
  let driver = engine.driver(engine.docker([engine.container(status)]))
  assert driver.made(engine.name("a")) == Ok(made)
}
