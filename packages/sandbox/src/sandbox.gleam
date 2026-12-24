//// Public entry of the sandbox module. Other packages import only this file.

import ffi
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox/allow_hosts/handler as allow_hosts
import sandbox/catalog as offers
import sandbox/domain
import sandbox/kubernetes/api
import sandbox/kubernetes/driver as kubernetes_driver
import sandbox/kubernetes/manifest
import sandbox/openshell/driver as openshell_driver
import sandbox/ports
import sandbox/read_denials/handler as read_denials
import sandbox/remove_sandbox/handler as remove_sandbox
import sandbox/run_command/handler as run_command
import sandbox/sandbox_state/handler as sandbox_state
import sandbox/start_sandbox/handler as start_sandbox
import sandbox/stop_idle/watch
import sandbox/stop_sandbox/handler as stop_sandbox

pub type Driver =
  ports.Driver

pub type State {
  Absent
  Running
  Changing
  Stopped
  Broken
}

pub type Output {
  /// `text` holds standard output and errors together.
  Output(text: String, exit_code: Int, timed_out: Bool, cut: Bool)
}

pub type Refusal {
  InvalidName
  InvalidCommand
  /// The outcome is unknown. Everything but a command may be repeated.
  Unavailable(detail: String)
  /// Start the sandbox, then repeat. The command did not run.
  NotRunning
  /// The start takes longer than usual. Ask again.
  NotReady
  /// The operator offers no image or size of this name. Nothing was done.
  UnknownImage
  UnknownSize
  /// The sandbox was made with another one, and its disk goes with it. Nothing
  /// was done.
  OtherImage
  OtherSize
  Failed(detail: String)
}

pub type Catalog =
  offers.Catalog

/// A choice that the catalog holds.
pub type Asked =
  offers.Asked

/// Reads `name=image@sha256:…` and `name=cpus:megabytes`, with commas between
/// them. The error names the wrong list: `images` or `sizes`.
pub fn offered(images: String, sizes: String) -> Result(Catalog, String) {
  offers.read(images, sizes)
}

/// The names of the images and of the sizes, for whoever checks them.
pub fn names(catalog: Catalog) -> #(List(String), List(String)) {
  offers.names(catalog)
}

/// The image and size of these names. There is no other one to fall back on.
pub fn resolve(
  catalog: Catalog,
  image image: Option(String),
  size size: Option(String),
) -> Result(Asked, Refusal) {
  offers.resolve(catalog, offers.Choice(image:, size:))
  |> result.map_error(misfit)
}

/// Refuses when the sandbox exists with another image or size than asked for.
pub fn fits(
  driver: Driver,
  name name: String,
  asked asked: Asked,
) -> Result(Nil, Refusal) {
  use <- bool.guard(asked == offers.Asked(None, None), Ok(Nil))
  use name <- result.try(domain.name(name) |> result.replace_error(InvalidName))
  use made <- result.try(driver.made(name) |> result.map_error(driver_refusal))
  offers.fits(made, asked) |> result.map_error(misfit)
}

fn misfit(misfit: offers.Misfit) -> Refusal {
  case misfit {
    offers.UnknownImage -> UnknownImage
    offers.UnknownSize -> UnknownSize
    offers.OtherImage -> OtherImage
    offers.OtherSize -> OtherSize
  }
}

/// How often `start` looks at the state: about a minute, a quarter of a second
/// apart.
const looks = 240

/// Runs sandboxes through the gateway of OpenShell. The directory holds
/// `ca.crt`, `tls.crt` and `tls.key`: whoever has the key may start sandboxes.
/// A sandbox reaches these hosts, over HTTPS, and nothing else.
pub fn openshell(
  host host: String,
  port port: Int,
  certificates directory: String,
  image image: String,
  memory_mb memory_mb: Int,
  cpus cpus: Int,
  hosts hosts: List(Host),
) -> Result(Driver, String) {
  let certificates =
    ffi.Certificates(
      authority: directory <> "/ca.crt",
      certificate: directory <> "/tls.crt",
      key: directory <> "/tls.key",
    )
  use channel <- result.map(ffi.open_grpc(
    name: "openshell",
    host:,
    port:,
    certificates:,
  ))
  openshell_driver.driver(
    channel,
    openshell_driver.Settings(image:, memory_mb:, cpus:, hosts:),
  )
}

/// Runs every sandbox as a pod with a disk of its own in one namespace. The
/// directory holds `ca.crt` and `token` of a service account that may create
/// pods there: whoever has the token may start sandboxes. The proxy decides
/// which hosts they reach.
pub fn kubernetes(
  host host: String,
  port port: Int,
  account account: String,
  namespace namespace: String,
  image image: String,
  memory_mb memory_mb: Int,
  cpus cpus: Int,
  disk_gb disk_gb: Int,
  placement placement: Placement,
  storage_class storage_class: Option(String),
  proxy_host proxy_host: String,
  proxy_port proxy_port: Int,
) -> Driver {
  kubernetes_driver.driver(
    api.Api(host:, port:, account:, namespace:),
    manifest.Settings(
      placement:,
      image:,
      memory_mb:,
      cpus:,
      disk_gb:,
      storage_class:,
    ),
    kubernetes_driver.Proxy(host: proxy_host, port: proxy_port),
  )
}

/// What happened to idle sandboxes, for the log of the caller.
pub type Idle {
  IdleStopped(name: String)
  /// It is tried again soon.
  IdleNotStopped(name: String, refusal: Refusal)
  /// Nobody knows which sandboxes run, so none was stopped.
  IdleUnknown(refusal: Refusal)
}

/// Stops every sandbox that nobody has used for so many seconds. The files stay,
/// programs that a command left behind do not. Supervise the second value, and
/// use only the first one for sandboxes: what goes past it is not counted.
pub fn stop_idle(
  driver: Driver,
  after_seconds after_seconds: Int,
  report report: fn(Idle) -> Nil,
) -> #(Driver, ChildSpecification(Nil)) {
  let counter = watch.new()
  let idle_ms = after_seconds * 1000
  let child =
    watch.supervised(
      counter,
      driver,
      idle_ms:,
      every_ms: int.clamp(idle_ms / 4, min: 1000, max: 60_000),
      report: fn(outcome) { idle(outcome) |> list.each(report) },
    )
  #(watch.counted(counter, driver), child)
}

fn idle(outcome: watch.Report) -> List(Idle) {
  case outcome {
    Error(error) -> [IdleUnknown(driver_refusal(error))]
    Ok(stops) -> {
      use #(name, stop) <- list.map(stops)
      case stop {
        Ok(Nil) -> IdleStopped(domain.value(name))
        Error(error) ->
          IdleNotStopped(domain.value(name), driver_refusal(error))
      }
    }
  }
}

/// Starts the sandbox with those of the operator's hosts that `allowed` names,
/// all of them for `None`.
pub fn start(
  driver: Driver,
  name name: String,
  allowed allowed: Option(List(String)),
  asked asked: Asked,
) -> Result(Nil, Refusal) {
  use refusal <- result.map_error(start_sandbox.handle(
    driver,
    name,
    allowed,
    asked,
    looks:,
  ))
  case refusal {
    start_sandbox.InvalidName -> InvalidName
    start_sandbox.NotReady -> NotReady
    start_sandbox.Misfit(found) -> misfit(found)
    start_sandbox.Driver(error) -> driver_refusal(error)
  }
}

/// Changes the hosts of a sandbox that runs and waits until they hold, so the
/// next command has them without a restart.
pub fn allow(
  driver: Driver,
  name name: String,
  allowed allowed: Option(List(String)),
) -> Result(Nil, Refusal) {
  use refusal <- result.map_error(allow_hosts.handle(
    driver,
    name,
    allowed,
    looks:,
  ))
  case refusal {
    allow_hosts.InvalidName -> InvalidName
    allow_hosts.NotReady -> NotReady
    allow_hosts.Driver(error) -> driver_refusal(error)
  }
}

/// The name of the sandbox that has this address, on Kubernetes.
pub fn at(
  driver: Driver,
  address address: String,
) -> Result(Option(String), Refusal) {
  driver.at(address)
  |> result.map(option.map(_, domain.value))
  |> result.map_error(driver_refusal)
}

/// Keeps the files of the agent. A command that runs is interrupted, with every
/// program it left behind, and its caller gets `Unavailable`. The stop only
/// begins here: they may still write for a moment, until `state` is `Stopped`.
pub fn stop(driver: Driver, name name: String) -> Result(Nil, Refusal) {
  use refusal <- result.map_error(stop_sandbox.handle(driver, name))
  case refusal {
    stop_sandbox.InvalidName -> InvalidName
    stop_sandbox.Driver(error) -> driver_refusal(error)
  }
}

/// Removes the files of the agent too.
pub fn remove(driver: Driver, name name: String) -> Result(Nil, Refusal) {
  use refusal <- result.map_error(remove_sandbox.handle(driver, name))
  case refusal {
    remove_sandbox.InvalidName -> InvalidName
    remove_sandbox.Driver(error) -> driver_refusal(error)
  }
}

pub fn state(driver: Driver, name name: String) -> Result(State, Refusal) {
  case sandbox_state.handle(driver, name) {
    Ok(domain.Absent) -> Ok(Absent)
    Ok(domain.Running) -> Ok(Running)
    Ok(domain.Changing) -> Ok(Changing)
    Ok(domain.Stopped) -> Ok(Stopped)
    Ok(domain.Broken) -> Ok(Broken)
    Error(sandbox_state.InvalidName) -> Error(InvalidName)
    Error(sandbox_state.Driver(error)) -> Error(driver_refusal(error))
  }
}

pub fn run(
  driver: Driver,
  name name: String,
  command command: String,
  seconds seconds: Int,
) -> Result(Output, Refusal) {
  case run_command.handle(driver, name, text: command, seconds:) {
    Ok(domain.Output(text:, exit_code:, timed_out:, cut:)) ->
      Ok(Output(text:, exit_code:, timed_out:, cut:))
    Error(run_command.InvalidName) -> Error(InvalidName)
    Error(run_command.InvalidCommand(_)) -> Error(InvalidCommand)
    Error(run_command.Driver(error)) -> Error(driver_refusal(error))
  }
}

/// A connection that a sandbox tried and was refused.
pub type Denial {
  /// `at` counts nanoseconds from 1970.
  Denial(sandbox: String, at: Int, text: String)
}

/// What `denials` told already.
pub type Seen =
  read_denials.Seen

pub fn nothing_seen() -> Seen {
  dict.new()
}

/// What the sandboxes were refused since the last look, for the log of the
/// caller: OpenShell forgets it. Empty on Kubernetes, where the proxy keeps a
/// log. After an error repeat with the same `seen`.
pub fn denials(
  driver: Driver,
  seen: Seen,
) -> Result(#(List(Denial), Seen), Refusal) {
  use #(told, seen) <- result.map(
    read_denials.handle(driver, seen) |> result.map_error(driver_refusal),
  )
  let told = {
    use #(sandbox, denial) <- list.map(told)
    Denial(sandbox:, at: denial.at, text: denial.text)
  }
  #(told, seen)
}

fn driver_refusal(error: ports.DriverError) -> Refusal {
  case error {
    ports.Unavailable(detail:) -> Unavailable(detail)
    ports.NotRunning -> NotRunning
    ports.Refused(detail:) -> Failed(detail)
  }
}

pub type Host =
  domain.Host

/// Reads names of hosts with commas between them.
pub fn hosts(text: String) -> Result(List(Host), Nil) {
  domain.hosts(text)
}

/// What two lists both allow. `None` is the whole list of the operator.
pub fn both(
  one: Option(List(String)),
  other: Option(List(String)),
) -> Option(List(String)) {
  domain.both(one, other)
}

/// The same rule for a list that is kept as text, sorted as written.
pub fn host_names(text: String) -> Result(List(String), Nil) {
  domain.hosts(text) |> result.map(list.map(_, domain.host_name))
}

/// Whether the list names this host and the operator allows it.
pub fn may_reach(
  ceiling: List(Host),
  allowed: Option(List(String)),
  host: String,
) -> Bool {
  domain.narrow(ceiling, allowed)
  |> list.any(fn(one) { domain.host_name(one) == host })
}

pub type Placement =
  manifest.Placement

pub fn default_placement() -> Placement {
  manifest.defaults()
}

pub fn placement(text: String) -> Result(Placement, Nil) {
  manifest.placement(text)
}
