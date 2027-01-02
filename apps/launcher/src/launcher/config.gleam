//// The only place in the launcher that reads the environment.

import envoy
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import metrics
import offers
import sandbox
import secret_store

/// The settings of the launcher.
pub type Config {
  Config(
    /// Bearer token of the hub. The keys of single sandboxes come from it.
    token: String,
    hub_url: String,
    driver: Driver,
    image: String,
    memory_mb: Int,
    cpus: Int,
    /// What an operation may name in place of those three.
    offered: offers.Catalog,
    /// A sandbox that nobody has used for so long stops. Its disk stays.
    idle_seconds: Int,
    bind: String,
    port: Int,
    /// Where the operator reads the metrics, or nowhere.
    metrics_port: Option(Int),
    /// One of several launchers, of which one works.
    election: Option(Election),
    /// How long a stop waits for the commands that run.
    drain_seconds: Int,
  )
}

/// The Lease of Kubernetes that the launchers share, and the pod of this one.
pub type Election {
  Election(lease: String, pod: String)
}

/// What runs the sandboxes.
pub type Driver {
  Docker(
    socket: String,
    /// Tells the sandboxes of this installation from others.
    installation: String,
    /// The container of the proxy, its port and the token of its questions.
    gate: String,
    gate_port: Int,
    gate_token: String,
    /// One that Docker knows by this name, such as `runsc` of gVisor.
    runtime: Option(String),
    /// What a sandbox may reach at most. The operator lists it.
    hosts: List(sandbox.Host),
  )
  Kubernetes(
    host: String,
    port: Int,
    /// Directory with `ca.crt` and `token` of the service account.
    account: String,
    namespace: String,
    disk_gb: Int,
    placement: sandbox.Placement,
    storage_class: Option(String),
    /// Where sandboxes find their proxy, which is this launcher.
    proxy_host: String,
    proxy_port: Int,
    /// The proxy behind it, which looks up names.
    upstream_host: String,
    upstream_port: Int,
    /// The one for the hosts that may have a private address, if there is one.
    private_upstream_host: Option(String),
    /// What a sandbox may reach. The operator lists it.
    hosts: List(sandbox.Host),
  )
  /// One other host. Its sandboxes have no way to the internet.
  Ssh(
    host: String,
    port: Int,
    user: String,
    /// Directory with `id_ed25519`.
    keys: String,
    /// Fingerprint of the ed25519 key of the host, `SHA256:…`.
    host_key: String,
    /// Where the sandboxes are on that host.
    root: String,
  )
}

/// What this process is.
pub type Role {
  Launcher(Config)
  /// The proxy of the sandboxes on Docker, apart from the launcher.
  Apart(Gate)
}

pub type Gate {
  Gate(
    launcher_url: String,
    token: String,
    bind: String,
    port: Int,
    /// The proxy behind it, which looks up names.
    upstream_host: String,
    upstream_port: Int,
    /// The one for the hosts that may have a private address, if there is one.
    private_upstream_host: Option(String),
  )
}

/// The setting by its name. Its value is not told, because it may be a secret.
pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
  /// The setting names a place in the secret store, which did not give it.
  NotRead(secret_store.NotRead)
}

const token_minimum = 32

/// Where Kubernetes puts the token of a pod.
const account = "/var/run/secrets/kubernetes.io/serviceaccount"

/// Reads the environment of the process, and from the secret store of the company
/// what stays there.
pub fn load() -> Result(Role, ConfigError) {
  use get <- result.try(
    secret_store.settings(envoy.all(), apart: [])
    |> result.map_error(NotRead),
  )
  case get("LAUNCHER_ROLE") {
    None -> read(get) |> result.map(Launcher)
    Some("gate") -> read_gate(get) |> result.map(Apart)
    Some(_) -> Error(Invalid("LAUNCHER_ROLE"))
  }
}

fn number_in(
  get: fn(String) -> Option(String),
  name: String,
  default: Int,
) -> Result(Int, ConfigError) {
  case get(name) |> option.unwrap(int.to_string(default)) |> int.parse {
    Ok(number) if number > 0 -> Ok(number)
    _ -> Error(Invalid(name))
  }
}

fn token_in(
  get: fn(String) -> Option(String),
  name: String,
) -> Result(String, ConfigError) {
  use token <- result.try(get(name) |> option.to_result(Missing(name)))
  case string.length(token) >= token_minimum {
    True -> Ok(token)
    False -> Error(Invalid(name))
  }
}

pub fn read_gate(
  get: fn(String) -> Option(String),
) -> Result(Gate, ConfigError) {
  let required = fn(name) { get(name) |> option.to_result(Missing(name)) }
  use launcher_url <- result.try(required("LAUNCHER_URL"))
  use token <- result.try(token_in(get, "SANDBOX_GATE_TOKEN"))
  use port <- result.try(number_in(get, "SANDBOX_PROXY_PORT", 4750))
  use upstream_host <- result.try(required("SANDBOX_UPSTREAM_HOST"))
  use upstream_port <- result.map(number_in(get, "SANDBOX_UPSTREAM_PORT", 4750))
  let private_upstream_host = get("SANDBOX_PRIVATE_UPSTREAM_HOST")
  let bind = get("BIND") |> option.unwrap("127.0.0.1")
  Gate(
    launcher_url:,
    token:,
    bind:,
    port:,
    upstream_host:,
    upstream_port:,
    private_upstream_host:,
  )
}

/// `get` gives the value of a variable, or none when it is not set.
pub fn read(get: fn(String) -> Option(String)) -> Result(Config, ConfigError) {
  let required = fn(name) { get(name) |> option.to_result(Missing(name)) }
  let number = fn(name, default) { number_in(get, name, default) }
  use token <- result.try(token_in(get, "LAUNCHER_TOKEN"))
  use hub_url <- result.try(required("KUMONREN_HUB_URL"))
  use _ <- result.try(check_hub_url(hub_url))
  // Without the variable a sandbox reaches nothing.
  let listed = fn() {
    get("SANDBOX_HOSTS")
    |> option.unwrap("")
    |> sandbox.hosts
    |> result.replace_error(Invalid("SANDBOX_HOSTS"))
  }
  let docker = fn() {
    let installation = get("SANDBOX_INSTALLATION") |> option.unwrap("kumonren")
    use _ <- result.try(check_installation(installation))
    use gate <- result.try(required("SANDBOX_GATE"))
    use gate_port <- result.try(number("SANDBOX_PROXY_PORT", 4750))
    use gate_token <- result.try(token_in(get, "SANDBOX_GATE_TOKEN"))
    use hosts <- result.map(listed())
    Docker(
      socket: get("DOCKER_SOCKET") |> option.unwrap("/var/run/docker.sock"),
      installation:,
      gate:,
      gate_port:,
      gate_token:,
      runtime: get("SANDBOX_RUNTIME"),
      hosts:,
    )
  }
  let kubernetes = fn() {
    use host <- result.try(required("KUBERNETES_SERVICE_HOST"))
    use port <- result.try(number("KUBERNETES_SERVICE_PORT", 443))
    use namespace <- result.try(required("SANDBOX_NAMESPACE"))
    use placement <- result.try(case get("SANDBOX_PLACEMENT") {
      None -> Ok(sandbox.default_placement())
      Some(text) ->
        sandbox.placement(text)
        |> result.replace_error(Invalid("SANDBOX_PLACEMENT"))
    })
    use disk_gb <- result.try(number("SANDBOX_DISK_GB", 2))
    use proxy_host <- result.try(required("SANDBOX_PROXY_HOST"))
    use proxy_port <- result.try(number("SANDBOX_PROXY_PORT", 4750))
    use upstream_host <- result.try(required("SANDBOX_UPSTREAM_HOST"))
    use upstream_port <- result.try(number("SANDBOX_UPSTREAM_PORT", 4750))
    use hosts <- result.map(listed())
    let account = get("KUBERNETES_ACCOUNT") |> option.unwrap(account)
    let storage_class = get("SANDBOX_STORAGE_CLASS")
    let private_upstream_host = get("SANDBOX_PRIVATE_UPSTREAM_HOST")
    Kubernetes(
      host:,
      port:,
      account:,
      namespace:,
      disk_gb:,
      placement:,
      storage_class:,
      proxy_host:,
      proxy_port:,
      upstream_host:,
      upstream_port:,
      private_upstream_host:,
      hosts:,
    )
  }
  let ssh = fn() {
    use host <- result.try(required("SANDBOX_SSH_HOST"))
    use port <- result.try(number("SANDBOX_SSH_PORT", 22))
    use user <- result.try(required("SANDBOX_SSH_USER"))
    use keys <- result.try(required("SANDBOX_SSH_KEYS"))
    use host_key <- result.try(required("SANDBOX_SSH_HOST_KEY"))
    use _ <- result.try(case string.starts_with(host_key, "SHA256:") {
      True -> Ok(Nil)
      False -> Error(Invalid("SANDBOX_SSH_HOST_KEY"))
    })
    let root =
      get("SANDBOX_SSH_ROOT") |> option.unwrap("/var/lib/kumonren-sandboxes")
    use _ <- result.try(case string.starts_with(root, "/") && root != "/" {
      True -> Ok(Nil)
      False -> Error(Invalid("SANDBOX_SSH_ROOT"))
    })
    // What this driver cannot give is refused, not silently left out.
    use _ <- result.map(
      list.try_each(
        [
          "SANDBOX_HOSTS", "SANDBOX_IMAGES", "SANDBOX_SIZES",
          "SANDBOX_MEMORY_MB", "SANDBOX_CPUS", "SANDBOX_DISK_GB",
        ],
        fn(name) {
          case get(name) {
            None | Some("") -> Ok(Nil)
            Some(_) -> Error(Invalid(name))
          }
        },
      ),
    )
    Ssh(host:, port:, user:, keys:, host_key:, root:)
  }
  use driver <- result.try(case get("SANDBOX_DRIVER") {
    None | Some("docker") -> docker()
    Some("kubernetes") -> kubernetes()
    Some("ssh") -> ssh()
    Some(_) -> Error(Invalid("SANDBOX_DRIVER"))
  })
  use image <- result.try(case driver {
    Ssh(..) -> Ok("")
    Docker(..) | Kubernetes(..) -> required("SANDBOX_IMAGE")
  })
  use memory_mb <- result.try(number("SANDBOX_MEMORY_MB", 1024))
  use cpus <- result.try(number("SANDBOX_CPUS", 1))
  use offered <- result.try(
    offers.read(
      get("SANDBOX_IMAGES") |> option.unwrap(""),
      get("SANDBOX_SIZES") |> option.unwrap(""),
    )
    |> result.map_error(fn(bad) { Invalid(offers.variable(bad)) }),
  )
  use idle_seconds <- result.try(number("SANDBOX_IDLE_SECONDS", 1800))
  use port <- result.try(number("PORT", 4100))
  use metrics_port <- result.try(
    get("KUMONREN_METRICS_PORT")
    |> metrics.port
    |> result.replace_error(Invalid("KUMONREN_METRICS_PORT")),
  )
  use election <- result.try(case get("SANDBOX_LEASE") {
    None -> Ok(None)
    Some(lease) ->
      case driver {
        Kubernetes(..) ->
          required("POD_NAME")
          |> result.map(fn(pod) { Some(Election(lease:, pod:)) })
        Docker(..) | Ssh(..) -> Error(Invalid("SANDBOX_LEASE"))
      }
  })
  use drain_seconds <- result.map(case get("KUMONREN_DRAIN_SECONDS") {
    None -> Ok(0)
    Some(_) -> number("KUMONREN_DRAIN_SECONDS", 1)
  })
  let bind = get("BIND") |> option.unwrap("127.0.0.1")
  Config(
    token:,
    hub_url:,
    driver:,
    image:,
    memory_mb:,
    cpus:,
    offered:,
    idle_seconds:,
    bind:,
    port:,
    metrics_port:,
    election:,
    drain_seconds:,
  )
}

/// It becomes the beginning of the names of containers, and of their paths.
fn check_installation(name: String) -> Result(Nil, ConfigError) {
  let allowed = "abcdefghijklmnopqrstuvwxyz0123456789-_"
  let fits = list.all(string.to_graphemes(name), string.contains(allowed, _))
  case fits && name != "" && !string.starts_with(name, "-") {
    True -> Ok(Nil)
    False -> Error(Invalid("SANDBOX_INSTALLATION"))
  }
}

/// Both callback paths are appended to this URL, never to a query or fragment.
fn check_hub_url(value: String) -> Result(Nil, ConfigError) {
  let valid = case uri.parse(value) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      host: Some(host),
      userinfo: None,
      query: None,
      fragment: None,
      ..,
    )) ->
      { scheme == "http" || scheme == "https" }
      && host != ""
      && !string.ends_with(value, "/")
    _ -> False
  }
  case valid {
    True -> Ok(Nil)
    False -> Error(Invalid("KUMONREN_HUB_URL"))
  }
}

/// For the log of a start that failed.
pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
    NotRead(failure) -> secret_store.not_read_to_string(failure)
  }
}
