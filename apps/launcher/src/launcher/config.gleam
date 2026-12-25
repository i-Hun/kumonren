//// The only place in the launcher that reads the environment.

import envoy
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import sandbox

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
    offered: sandbox.Catalog,
    /// A sandbox that nobody has used for so long stops. Its disk stays.
    idle_seconds: Int,
    bind: String,
    port: Int,
  )
}

/// What runs the sandboxes.
pub type Driver {
  OpenShell(
    host: String,
    port: Int,
    /// Directory with `ca.crt`, `tls.crt` and `tls.key`.
    certificates: String,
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
    /// What a sandbox may reach. The operator lists it.
    hosts: List(sandbox.Host),
  )
}

pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
}

const token_minimum = 32

/// Where Kubernetes puts the token of a pod.
const account = "/var/run/secrets/kubernetes.io/serviceaccount"

pub fn load() -> Result(Config, ConfigError) {
  read(envoy.get)
}

pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Config, ConfigError) {
  let required = fn(name) { get(name) |> result.replace_error(Missing(name)) }
  let number = fn(name, default) {
    case get(name) |> result.unwrap(int.to_string(default)) |> int.parse {
      Ok(number) if number > 0 -> Ok(number)
      _ -> Error(Invalid(name))
    }
  }
  use token <- result.try(required("LAUNCHER_TOKEN"))
  use token <- result.try(case string.length(token) >= token_minimum {
    True -> Ok(token)
    False -> Error(Invalid("LAUNCHER_TOKEN"))
  })
  use hub_url <- result.try(required("KUMONREN_HUB_URL"))
  use _ <- result.try(check_hub_url(hub_url))
  // Without the variable a sandbox reaches nothing.
  let listed = fn() {
    get("SANDBOX_HOSTS")
    |> result.unwrap("")
    |> sandbox.hosts
    |> result.replace_error(Invalid("SANDBOX_HOSTS"))
  }
  let openshell = fn() {
    use host <- result.try(required("OPENSHELL_HOST"))
    use port <- result.try(number("OPENSHELL_PORT", 8080))
    use certificates <- result.try(required("OPENSHELL_CERTIFICATES"))
    use hosts <- result.map(listed())
    OpenShell(host:, port:, certificates:, hosts:)
  }
  let kubernetes = fn() {
    use host <- result.try(required("KUBERNETES_SERVICE_HOST"))
    use port <- result.try(number("KUBERNETES_SERVICE_PORT", 443))
    use namespace <- result.try(required("SANDBOX_NAMESPACE"))
    use placement <- result.try(case get("SANDBOX_PLACEMENT") {
      Error(_) -> Ok(sandbox.default_placement())
      Ok(text) ->
        sandbox.placement(text)
        |> result.replace_error(Invalid("SANDBOX_PLACEMENT"))
    })
    use disk_gb <- result.try(number("SANDBOX_DISK_GB", 2))
    use proxy_host <- result.try(required("SANDBOX_PROXY_HOST"))
    use proxy_port <- result.try(number("SANDBOX_PROXY_PORT", 4750))
    use upstream_host <- result.try(required("SANDBOX_UPSTREAM_HOST"))
    use upstream_port <- result.try(number("SANDBOX_UPSTREAM_PORT", 4750))
    use hosts <- result.map(listed())
    let account = get("KUBERNETES_ACCOUNT") |> result.unwrap(account)
    let storage_class = get("SANDBOX_STORAGE_CLASS") |> option.from_result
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
      hosts:,
    )
  }
  use driver <- result.try(case get("SANDBOX_DRIVER") {
    Error(Nil) | Ok("openshell") -> openshell()
    Ok("kubernetes") -> kubernetes()
    Ok(_) -> Error(Invalid("SANDBOX_DRIVER"))
  })
  use image <- result.try(required("SANDBOX_IMAGE"))
  use memory_mb <- result.try(number("SANDBOX_MEMORY_MB", 1024))
  use cpus <- result.try(number("SANDBOX_CPUS", 1))
  use offered <- result.try(
    sandbox.offered(
      get("SANDBOX_IMAGES") |> result.unwrap(""),
      get("SANDBOX_SIZES") |> result.unwrap(""),
    )
    |> result.map_error(fn(list) {
      Invalid("SANDBOX_" <> string.uppercase(list))
    }),
  )
  use idle_seconds <- result.try(number("SANDBOX_IDLE_SECONDS", 1800))
  use port <- result.map(number("PORT", 4100))
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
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
  )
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

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
