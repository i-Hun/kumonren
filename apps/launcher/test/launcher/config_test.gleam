import gleam/dict
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import launcher/config.{Config, Invalid, Kubernetes, Missing, OpenShell}
import sandbox

const token = "0123456789abcdef0123456789abcdef"

fn read(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let values =
    dict.from_list([
      #("LAUNCHER_TOKEN", token),
      #("KUMONREN_HUB_URL", "http://hub:4000"),
      #("OPENSHELL_HOST", "openshell"),
      #("OPENSHELL_CERTIFICATES", "/keys"),
      #("SANDBOX_IMAGE", "sandbox:1"),
    ])
    |> dict.merge(dict.from_list(changes))
    |> dict.filter(fn(_, value) { value != "" })
  config.read(dict.get(values, _))
}

pub fn defaults_test() -> Nil {
  let assert Ok(empty) = sandbox.offered("", "")
  assert read([])
    == Ok(Config(
      token:,
      hub_url: "http://hub:4000",
      driver: OpenShell(
        host: "openshell",
        port: 8080,
        certificates: "/keys",
        hosts: [],
      ),
      image: "sandbox:1",
      memory_mb: 1024,
      cpus: 1,
      offered: empty,
      idle_seconds: 1800,
      bind: "127.0.0.1",
      port: 4100,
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
  assert read([#("OPENSHELL_CERTIFICATES", "")])
    == Error(Missing("OPENSHELL_CERTIFICATES"))
  assert read([#("SANDBOX_IMAGE", "")]) == Error(Missing("SANDBOX_IMAGE"))
  assert read([#("SANDBOX_MEMORY_MB", "0")])
    == Error(Invalid("SANDBOX_MEMORY_MB"))
  assert read([#("SANDBOX_CPUS", "two")]) == Error(Invalid("SANDBOX_CPUS"))
  assert read([#("SANDBOX_IDLE_SECONDS", "0")])
    == Error(Invalid("SANDBOX_IDLE_SECONDS"))
}

/// Only what Kubernetes needs: nothing of OpenShell is set.
fn read_kubernetes(
  changes: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  read([
    #("SANDBOX_DRIVER", "kubernetes"),
    #("OPENSHELL_HOST", ""),
    #("OPENSHELL_CERTIFICATES", ""),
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
      hosts: [],
    )
}

pub fn hosts_are_a_list_of_the_operator_test() -> Nil {
  let assert Ok(config) = read([#("SANDBOX_HOSTS", "pypi.org, example.com")])
  let assert OpenShell(hosts:, ..) = config.driver
  assert Ok(hosts) == sandbox.hosts("pypi.org,example.com")
  assert read([#("SANDBOX_HOSTS", "pypi.org,*")])
    == Error(Invalid("SANDBOX_HOSTS"))
}

pub fn driver_is_chosen_by_name_test() -> Nil {
  let assert Ok(config) = read([#("SANDBOX_DRIVER", "openshell")])
  let assert OpenShell(..) = config.driver
  assert read([#("SANDBOX_DRIVER", "docker")])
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
  assert result.is_ok(sandbox.resolve(
    config.offered,
    image: data,
    size: Some("large"),
  ))
  assert sandbox.resolve(config.offered, image: Some("ops"), size: None)
    == Error(sandbox.UnknownImage)
  assert read([#("SANDBOX_IMAGES", "data=tools:latest")])
    == Error(Invalid("SANDBOX_IMAGES"))
  assert read([#("SANDBOX_SIZES", "large=4")])
    == Error(Invalid("SANDBOX_SIZES"))
}
