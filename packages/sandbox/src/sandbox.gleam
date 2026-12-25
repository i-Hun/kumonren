//// Public entry of the sandbox module. Other packages import only this file.

import gleam/dict
import gleam/list
import gleam/option.{type Option}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox/allow_hosts/handler as allow_hosts
import sandbox/domain
import sandbox/kubernetes/api
import sandbox/kubernetes/driver as kubernetes_driver
import sandbox/kubernetes/manifest
import sandbox/openshell/driver as openshell_driver
import sandbox/ports
import sandbox/read_denials/handler as read_denials
import sandbox/refusals
import sandbox/remove_sandbox/handler as remove_sandbox
import sandbox/run_command/handler as run_command
import sandbox/sandbox_state/handler as sandbox_state
import sandbox/start_sandbox/handler as start_sandbox
import sandbox/stop_idle/watch
import sandbox/stop_sandbox/handler as stop_sandbox

/// What runs the sandboxes. Built by `openshell` or `kubernetes`.
pub type Driver =
  ports.Driver

/// `Changing` is on its way to another state; `Broken` comes back with `start`.
pub type State {
  Absent
  Running
  Changing
  Stopped
  Broken
}

/// What the command left behind. `extent` tells if the end of `text` is gone.
pub type Output {
  /// `text` holds standard output and errors together.
  Output(text: String, exit_code: Int, ending: Ending, extent: Extent)
}

/// How a command came to its end.
pub type Ending {
  Exited
  /// Its time was over.
  TimedOut
}

/// Whether an output holds all that the command printed.
pub type Extent {
  Whole
  Cut
}

/// Why nothing was done, or why nobody knows.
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

/// The image and size that a sandbox is asked to be made with.
pub type Asked =
  domain.Asked

/// An image by its name and reference, a size by its name, processors and
/// megabytes of memory. `None` asks for nothing.
pub fn asked(
  image image: Option(#(String, String)),
  size size: Option(#(String, Int, Int)),
) -> Asked {
  domain.asked(image, size)
}

/// Refuses when the sandbox exists with another image or size than asked for.
pub fn fits(
  driver: Driver,
  name name: String,
  asked asked: Asked,
) -> Result(Nil, Refusal) {
  refusals.fits(driver, name, asked) |> result.map_error(refusal)
}

/// Why there is no driver. A gateway that does not answer is no such failure.
pub type OpenShellFailure =
  openshell_driver.Failure

/// For the log of a start that failed.
pub fn openshell_failure_to_string(failure: OpenShellFailure) -> String {
  openshell_driver.failure_to_string(failure)
}

/// How often `start` looks at the state: for a minute, every quarter second.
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
) -> Result(Driver, OpenShellFailure) {
  openshell_driver.connect(
    host:,
    port:,
    certificates: directory,
    settings: openshell_driver.Settings(image:, memory_mb:, cpus:, hosts:),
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
  use outcome <- watch.stopping(driver, after_seconds:)
  idle(outcome) |> list.each(report)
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

/// Returns when the sandbox takes commands, whatever state it was in. A new one
/// gets an empty disk, any other keeps its files. It reaches those of the
/// operator's hosts that `allowed` names, all of them for `None`.
pub fn start(
  driver: Driver,
  name name: String,
  allowed allowed: Option(List(String)),
  asked asked: Asked,
) -> Result(Nil, Refusal) {
  start_sandbox.handle(driver, name, allowed, asked, looks:)
  |> result.map_error(fn(found) { refusal(refusals.start(found)) })
}

/// Changes the hosts of a running sandbox and waits until they hold.
pub fn allow(
  driver: Driver,
  name name: String,
  allowed allowed: Option(List(String)),
) -> Result(Nil, Refusal) {
  allow_hosts.handle(driver, name, allowed, looks:)
  |> result.map_error(fn(found) { refusal(refusals.allow(found)) })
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
  stop_sandbox.handle(driver, name)
  |> result.map_error(fn(found) { refusal(refusals.stop(found)) })
}

/// Removes the files of the agent too.
pub fn remove(driver: Driver, name name: String) -> Result(Nil, Refusal) {
  remove_sandbox.handle(driver, name)
  |> result.map_error(fn(found) { refusal(refusals.remove(found)) })
}

/// How many sandboxes are not stopped.
pub fn awake(driver: Driver) -> Result(Int, Refusal) {
  driver.awake()
  |> result.map(list.length)
  |> result.map_error(driver_refusal)
}

/// The sandbox at this moment. A name that nobody has started is `Absent`.
pub fn state(driver: Driver, name name: String) -> Result(State, Refusal) {
  case sandbox_state.handle(driver, name) {
    Ok(domain.Absent) -> Ok(Absent)
    Ok(domain.Running) -> Ok(Running)
    Ok(domain.Changing) -> Ok(Changing)
    Ok(domain.Stopped) -> Ok(Stopped)
    Ok(domain.Broken) -> Ok(Broken)
    Error(found) -> Error(refusal(refusals.state(found)))
  }
}

/// Runs a text in bash. It is never repeated here: after `Unavailable` the
/// command may have run.
pub fn run(
  driver: Driver,
  name name: String,
  command command: String,
  seconds seconds: Int,
) -> Result(Output, Refusal) {
  case run_command.handle(driver, name, text: command, seconds:) {
    Ok(domain.Output(text:, exit_code:, ending:, extent:)) ->
      Ok(
        Output(
          text:,
          exit_code:,
          ending: case ending {
            domain.Exited -> Exited
            domain.TimedOut -> TimedOut
          },
          extent: case extent {
            domain.Whole -> Whole
            domain.Cut -> Cut
          },
        ),
      )
    Error(found) -> Error(refusal(refusals.run(found)))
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

/// For the first look.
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

fn refusal(refused: refusals.Refused) -> Refusal {
  case refused {
    refusals.BadName -> InvalidName
    refusals.BadCommand -> InvalidCommand
    refusals.StillChanging -> NotReady
    refusals.Mismatch(domain.OtherImage) -> OtherImage
    refusals.Mismatch(domain.OtherSize) -> OtherSize
    refusals.Broke(error) -> driver_refusal(error)
  }
}

fn driver_refusal(error: ports.DriverError) -> Refusal {
  case error {
    ports.Unavailable(detail:) -> Unavailable(detail)
    ports.NotRunning -> NotRunning
    ports.Refused(detail:) -> Failed(detail)
  }
}

/// A host that sandboxes may reach. Built by `hosts`.
pub type Host =
  domain.Host

/// The first name in the list that cannot be used, and why.
pub type InvalidHost =
  domain.InvalidHost

/// Reads names of hosts with commas between them.
pub fn hosts(text: String) -> Result(List(Host), InvalidHost) {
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
pub fn host_names(text: String) -> Result(List(String), InvalidHost) {
  domain.hosts(text) |> result.map(list.map(_, domain.host_name))
}

/// Whether the list names this host and the operator allows it.
pub fn may_reach(
  ceiling: List(Host),
  allowed: Option(List(String)),
  host: String,
) -> Bool {
  domain.may_reach(ceiling, allowed, host)
}

/// On which nodes the pods run and how they get their image.
pub type Placement =
  manifest.Placement

/// Any node, and an image that needs no secret.
pub fn default_placement() -> Placement {
  manifest.defaults()
}

/// Why a text is no placement.
pub type InvalidPlacement =
  manifest.InvalidPlacement

/// Reads the JSON that the Helm chart writes. All four fields have to be there.
pub fn placement(text: String) -> Result(Placement, InvalidPlacement) {
  manifest.placement(text)
}
