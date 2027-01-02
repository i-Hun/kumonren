import envoy
import gleam/dict
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import launcher/config.{Config, Docker, Invalid, Kubernetes, Missing, Ssh}
import offers
import sandbox

const token = "test-only-test-only-test-only-00"

const gate_token = "gate-only-gate-only-gate-only-00"

fn read(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let values =
    dict.from_list([
      #("LAUNCHER_TOKEN", token),
      #("KUMONREN_HUB_URL", "http://hub:4000"),
      #("SANDBOX_GATE", "kumonren-gate"),
      #("SANDBOX_GATE_TOKEN", gate_token),
      #("SANDBOX_IMAGE", "sandbox:1"),
    ])
    |> dict.merge(dict.from_list(changes))
    |> dict.filter(fn(_, value) { value != "" })
  config.read(fn(name) { dict.get(values, name) |> option.from_result })
}

pub fn defaults_test() -> Nil {
  let assert Ok(empty) = offers.read("", "")
  assert read([])
    == Ok(Config(
      token:,
      hub_url: "http://hub:4000",
      driver: Docker(
        socket: "/var/run/docker.sock",
        installation: "kumonren",
        gate: "kumonren-gate",
        gate_port: 4750,
        gate_token:,
        runtime: None,
        hosts: [],
      ),
      image: "sandbox:1",
      memory_mb: 1024,
      cpus: 1,
      offered: empty,
      idle_seconds: 1800,
      bind: "127.0.0.1",
      port: 4100,
      metrics_port: None,
      election: None,
      drain_seconds: 0,
    ))
}

pub fn the_hub_address_is_required_for_admission_test() -> Nil {
  assert read([#("KUMONREN_HUB_URL", "")]) == Error(Missing("KUMONREN_HUB_URL"))
  assert read([#("KUMONREN_HUB_URL", "hub")])
    == Error(Invalid("KUMONREN_HUB_URL"))
  assert read([#("KUMONREN_HUB_URL", "http://hub/")])
    == Error(Invalid("KUMONREN_HUB_URL"))
  assert read([#("KUMONREN_HUB_URL", "https://hub?x=1")])
    == Error(Invalid("KUMONREN_HUB_URL"))
  assert read([#("KUMONREN_HUB_URL", "http://hub#path")])
    == Error(Invalid("KUMONREN_HUB_URL"))
}

pub fn every_problem_names_its_variable_test() -> Nil {
  assert read([#("LAUNCHER_TOKEN", "")]) == Error(Missing("LAUNCHER_TOKEN"))
  assert read([#("LAUNCHER_TOKEN", "short")])
    == Error(Invalid("LAUNCHER_TOKEN"))
  assert read([#("SANDBOX_GATE", "")]) == Error(Missing("SANDBOX_GATE"))
  assert read([#("SANDBOX_GATE_TOKEN", "")])
    == Error(Missing("SANDBOX_GATE_TOKEN"))
  assert read([#("SANDBOX_GATE_TOKEN", "short")])
    == Error(Invalid("SANDBOX_GATE_TOKEN"))
  assert read([#("SANDBOX_INSTALLATION", "a/../b")])
    == Error(Invalid("SANDBOX_INSTALLATION"))
  assert read([#("SANDBOX_IMAGE", "")]) == Error(Missing("SANDBOX_IMAGE"))
  assert read([#("SANDBOX_MEMORY_MB", "0")])
    == Error(Invalid("SANDBOX_MEMORY_MB"))
  assert read([#("SANDBOX_CPUS", "two")]) == Error(Invalid("SANDBOX_CPUS"))
  assert read([#("SANDBOX_IDLE_SECONDS", "0")])
    == Error(Invalid("SANDBOX_IDLE_SECONDS"))
}

/// Only what Kubernetes needs: nothing of Docker is set.
fn read_kubernetes(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  read([
    #("SANDBOX_DRIVER", "kubernetes"),
    #("SANDBOX_GATE", ""),
    #("SANDBOX_GATE_TOKEN", ""),
    #("KUBERNETES_SERVICE_HOST", "10.96.0.1"),
    #("SANDBOX_NAMESPACE", "agents"),
    #("SANDBOX_PROXY_HOST", "launcher"),
    #("SANDBOX_UPSTREAM_HOST", "egress"),
    ..changes
  ])
}

pub fn malformed_placement_fails_closed_test() -> Nil {
  assert read_kubernetes([#("SANDBOX_PLACEMENT", "bad")])
    == Error(Invalid("SANDBOX_PLACEMENT"))
}

pub fn kubernetes_defaults_test() -> Nil {
  let assert Ok(config) = read_kubernetes([])
  assert config.driver
    == Kubernetes(
      host: "10.96.0.1",
      port: 443,
      account: "/var/run/secrets/kubernetes.io/serviceaccount",
      namespace: "agents",
      disk_gb: 2,
      placement: sandbox.default_placement(),
      storage_class: None,
      proxy_host: "launcher",
      proxy_port: 4750,
      upstream_host: "egress",
      upstream_port: 4750,
      private_upstream_host: None,
      hosts: [],
    )
}

pub fn kubernetes_settings_test() -> Nil {
  let assert Ok(config) =
    read_kubernetes([
      #("KUBERNETES_SERVICE_PORT", "6443"),
      #("KUBERNETES_ACCOUNT", "/account"),
      #("SANDBOX_DISK_GB", "5"),
      #("SANDBOX_STORAGE_CLASS", "fast"),
      #("SANDBOX_PROXY_PORT", "4751"),
      #("SANDBOX_PRIVATE_UPSTREAM_HOST", "egress-private"),
    ])
  assert config.driver
    == Kubernetes(
      host: "10.96.0.1",
      port: 6443,
      account: "/account",
      namespace: "agents",
      disk_gb: 5,
      placement: sandbox.default_placement(),
      storage_class: Some("fast"),
      proxy_host: "launcher",
      proxy_port: 4751,
      upstream_host: "egress",
      upstream_port: 4750,
      private_upstream_host: Some("egress-private"),
      hosts: [],
    )
}

pub fn hosts_are_a_list_of_the_operator_test() -> Nil {
  let assert Ok(config) = read([#("SANDBOX_HOSTS", "pypi.org, example.com")])
  let assert Docker(hosts:, ..) = config.driver
  assert Ok(hosts) == sandbox.hosts("pypi.org,example.com")
  assert read([#("SANDBOX_HOSTS", "pypi.org,*.org")])
    == Error(Invalid("SANDBOX_HOSTS"))
}

pub fn driver_is_chosen_by_name_test() -> Nil {
  let assert Ok(config) =
    read([#("SANDBOX_DRIVER", "docker"), #("SANDBOX_RUNTIME", "runsc")])
  let assert Docker(runtime: Some("runsc"), ..) = config.driver
  assert read([#("SANDBOX_DRIVER", "openshell")])
    == Error(Invalid("SANDBOX_DRIVER"))
}

pub fn every_problem_of_kubernetes_names_its_variable_test() -> Nil {
  assert read_kubernetes([#("KUBERNETES_SERVICE_HOST", "")])
    == Error(Missing("KUBERNETES_SERVICE_HOST"))
  assert read_kubernetes([#("SANDBOX_NAMESPACE", "")])
    == Error(Missing("SANDBOX_NAMESPACE"))
  assert read_kubernetes([#("SANDBOX_PROXY_HOST", "")])
    == Error(Missing("SANDBOX_PROXY_HOST"))
  assert read_kubernetes([#("KUBERNETES_SERVICE_PORT", "https")])
    == Error(Invalid("KUBERNETES_SERVICE_PORT"))
  assert read_kubernetes([#("SANDBOX_DISK_GB", "0")])
    == Error(Invalid("SANDBOX_DISK_GB"))
}

pub fn the_operator_offers_images_by_digest_and_sizes_test() -> Nil {
  let digest = string.repeat("a", 64)
  let assert Ok(config) =
    read([
      #("SANDBOX_IMAGES", "data=tools@sha256:" <> digest),
      #("SANDBOX_SIZES", "large=4:8192"),
    ])
  let data = Some("data")
  assert result.is_ok(offers.resolve(
    config.offered,
    offers.Choice(data, Some("large")),
  ))
  assert offers.resolve(config.offered, offers.Choice(Some("ops"), None))
    == Error(offers.UnknownImage)
  assert read([#("SANDBOX_IMAGES", "data=tools:latest")])
    == Error(Invalid("SANDBOX_IMAGES"))
  assert read([#("SANDBOX_SIZES", "large=4")])
    == Error(Invalid("SANDBOX_SIZES"))
}

pub fn the_metrics_port_is_off_without_the_variable_test() -> Nil {
  let name = "KUMONREN_METRICS_PORT"
  let assert Ok(off) = read([])
  let assert Ok(on) = read([#(name, "9464")])
  assert off.metrics_port == None
  assert on.metrics_port == Some(9464)
  assert read([#(name, "70000")]) == Error(config.Invalid(name))
}

/// Only what SSH needs: no image and nothing of Docker.
fn read_ssh(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  read([
    #("SANDBOX_DRIVER", "ssh"),
    #("SANDBOX_GATE", ""),
    #("SANDBOX_GATE_TOKEN", ""),
    #("SANDBOX_IMAGE", ""),
    #("SANDBOX_SSH_HOST", "build.example"),
    #("SANDBOX_SSH_USER", "kumonren"),
    #("SANDBOX_SSH_KEYS", "/ssh"),
    #("SANDBOX_SSH_HOST_KEY", "SHA256:abc"),
    ..changes
  ])
}

pub fn ssh_settings_test() -> Nil {
  let assert Ok(config) = read_ssh([])
  assert config.driver
    == Ssh(
      host: "build.example",
      port: 22,
      user: "kumonren",
      keys: "/ssh",
      host_key: "SHA256:abc",
      root: "/var/lib/kumonren-sandboxes",
    )
  let assert Ok(config) =
    read_ssh([
      #("SANDBOX_SSH_PORT", "2222"),
      #("SANDBOX_SSH_ROOT", "/srv/sandboxes"),
    ])
  assert config.driver
    == Ssh(
      host: "build.example",
      port: 2222,
      user: "kumonren",
      keys: "/ssh",
      host_key: "SHA256:abc",
      root: "/srv/sandboxes",
    )
}

pub fn ssh_refuses_what_it_cannot_give_test() -> Nil {
  assert read_ssh([#("SANDBOX_HOSTS", "pypi.org")])
    == Error(Invalid("SANDBOX_HOSTS"))
  assert read_ssh([#("SANDBOX_IMAGES", "python=python:3")])
    == Error(Invalid("SANDBOX_IMAGES"))
  assert read_ssh([#("SANDBOX_SIZES", "big=4:8192")])
    == Error(Invalid("SANDBOX_SIZES"))
  assert read_ssh([#("SANDBOX_MEMORY_MB", "512")])
    == Error(Invalid("SANDBOX_MEMORY_MB"))
  assert read_ssh([#("SANDBOX_CPUS", "2")]) == Error(Invalid("SANDBOX_CPUS"))
  assert read_ssh([#("SANDBOX_SSH_ROOT", "sandboxes")])
    == Error(Invalid("SANDBOX_SSH_ROOT"))
  assert read_ssh([#("SANDBOX_SSH_KEYS", "")])
    == Error(Missing("SANDBOX_SSH_KEYS"))
  assert read_ssh([#("SANDBOX_SSH_HOST_KEY", "ssh-ed25519 AAAA")])
    == Error(Invalid("SANDBOX_SSH_HOST_KEY"))
}

/// A place in the secret store is not taken for the secret itself.
pub fn the_token_may_stay_in_the_secret_store_test() -> Nil {
  let name = "LAUNCHER_TOKEN"
  let before = envoy.get(name)
  envoy.set(name, "vault:secret/data/kumonren/launcher#token")
  let loaded = config.load()
  case before {
    Ok(value) -> envoy.set(name, value)
    Error(Nil) -> envoy.unset(name)
  }
  let assert Error(config.NotRead(_) as error) = loaded
  assert config.describe(error)
    == name
    <> " cannot be read from the secret store: KUMONREN_VAULT_ADDR is not set"
}

/// Only on Kubernetes can several launchers agree on the one that works.
pub fn an_election_needs_a_lease_and_a_pod_test() -> Nil {
  let assert Ok(Config(election: None, ..)) = read_kubernetes([])
  let assert Ok(Config(election:, drain_seconds: 630, ..)) =
    read_kubernetes([
      #("SANDBOX_LEASE", "kumonren-launcher"),
      #("POD_NAME", "kumonren-launcher-1"),
      #("KUMONREN_DRAIN_SECONDS", "630"),
    ])
    as "a whole election"
  assert election
    == Some(config.Election("kumonren-launcher", "kumonren-launcher-1"))
  assert read_kubernetes([#("SANDBOX_LEASE", "l")])
    == Error(Missing("POD_NAME"))
  assert read([#("SANDBOX_LEASE", "l"), #("POD_NAME", "p")])
    == Error(Invalid("SANDBOX_LEASE"))
}

/// The gate needs neither the token of the launcher nor an address of the hub.
pub fn the_gate_apart_has_settings_of_its_own_test() -> Nil {
  let values = [
    #("LAUNCHER_URL", "http://launcher:4100"),
    #("SANDBOX_GATE_TOKEN", gate_token),
    #("SANDBOX_UPSTREAM_HOST", "egress"),
  ]
  let read = fn(values) {
    let values = dict.from_list(values)
    config.read_gate(fn(name) { dict.get(values, name) |> option.from_result })
  }
  assert read(values)
    == Ok(config.Gate(
      launcher_url: "http://launcher:4100",
      token: gate_token,
      bind: "127.0.0.1",
      port: 4750,
      upstream_host: "egress",
      upstream_port: 4750,
      private_upstream_host: None,
    ))
  let assert [_, ..rest] = values
  assert read(rest) == Error(Missing("LAUNCHER_URL"))
}
