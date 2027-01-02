import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import sandbox/docker/engine
import sandbox/docker/manifest.{Place, Settings}
import sandbox/domain.{Asked, AskedImage, AskedSize}

fn at(text: String, path: List(String), decoder: decode.Decoder(a)) -> a {
  let assert Ok(found) = json.parse(text, decode.at(path, decoder))
  found
}

fn container(settings: manifest.Settings, asked: domain.Asked) -> String {
  manifest.container(settings, engine.name("a"), asked, "files", Place(33))
  |> json.to_string
}

pub fn a_sandbox_has_no_rights_on_the_computer_test() -> Nil {
  let made = container(engine.settings(), Asked(None, None))
  assert at(made, ["HostConfig", "ReadonlyRootfs"], decode.bool)
  assert at(made, ["HostConfig", "CapDrop"], decode.list(decode.string))
    == ["ALL"]
  assert at(made, ["HostConfig", "SecurityOpt"], decode.list(decode.string))
    == ["no-new-privileges:true"]
  assert at(made, ["HostConfig", "PidsLimit"], decode.int) == 512
  assert at(made, ["HostConfig", "Memory"], decode.int) == 1_073_741_824
  assert at(made, ["HostConfig", "MemorySwap"], decode.int) == 1_073_741_824
  assert at(made, ["HostConfig", "NetworkMode"], decode.string)
    == "home-sandbox-a"
  // A program could fill the disk of the computer through it.
  assert at(made, ["HostConfig", "LogConfig", "Type"], decode.string) == "none"
  assert at(
      made,
      ["HostConfig", "Mounts"],
      decode.list(decode.at(["Type"], decode.string)),
    )
    == ["volume", "volume"]
  assert at(made, ["User"], decode.string) == "10001:10001"
  use wide <- list.each(["Privileged", "Binds", "CapAdd", "Runtime", "PortBind"])
  assert !string.contains(made, wide)
}

pub fn an_operator_chooses_image_size_and_runtime_test() -> Nil {
  let settings = Settings(..engine.settings(), runtime: Some("runsc"))
  let asked =
    Asked(
      Some(AskedImage("data", "registry.test/data@sha256:1")),
      Some(AskedSize("large", 2, 4096)),
    )
  let made = container(settings, asked)
  assert at(made, ["Image"], decode.string) == "registry.test/data@sha256:1"
  assert at(made, ["HostConfig", "NanoCpus"], decode.int) == 2_000_000_000
  assert at(made, ["HostConfig", "Runtime"], decode.string) == "runsc"
  assert at(made, ["Labels", domain.size_label], decode.string) == "large"
}

/// The address of the computer on the bridge would be a way to every program
/// that listens there, and the next sandbox is in another network.
pub fn a_network_leads_to_the_proxy_only_test() -> Nil {
  let made =
    manifest.network(engine.settings(), engine.name("a"), Place(33))
    |> json.to_string
  assert at(made, ["Internal"], decode.bool)
  assert at(
      made,
      ["Options", "com.docker.network.bridge.gateway_mode_ipv4"],
      decode.string,
    )
    == "isolated"
  assert manifest.subnet(Place(33)) == "10.213.1.8/29"
  assert manifest.subnet(Place(manifest.places - 1)) == "10.213.255.248/29"
  let sandbox = container(engine.settings(), Asked(None, None))
  assert string.contains(sandbox, "\"IPv4Address\":\"10.213.1.11\"")
  assert string.contains(sandbox, "HTTPS_PROXY=http://10.213.1.10:4750")
}
