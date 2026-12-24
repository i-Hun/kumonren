//// Starts sandboxes and runs commands in them. Only it may ask for one, from
//// the OpenShell gateway, which owns the Docker socket, or from Kubernetes. So
//// it offers little and takes no image, limit or path from a caller, and of the
//// network only a list that narrows the one of the operator. What a sandbox was
//// refused goes into its own log and into the action log of the hub.

import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import launcher/config.{type Config}
import launcher/denials
import launcher/gate
import launcher/hosts
import launcher/refusals
import launcher/report
import launcher/router.{Context}
import mist
import sandbox
import wisp
import wisp/wisp_mist

pub fn main() -> Nil {
  wisp.configure_logger()
  let started =
    config.load() |> result.map_error(config.describe) |> result.try(start)
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(reason) -> panic as { "launcher did not start: " <> reason }
  }
}

fn start(config: Config) -> Result(Nil, String) {
  use driver <- result.try(driver(config))
  let #(driver, idle) =
    sandbox.stop_idle(
      driver,
      after_seconds: config.idle_seconds,
      report: log_idle,
    )
  let book = hosts.new()
  let context =
    Context(
      start: fn(name, allowance) {
        use asked <- result.try(sandbox.resolve(
          config.offered,
          image: allowance.image,
          size: allowance.size,
        ))
        hosts.start_fitting(
          book,
          name,
          allowance.hosts,
          busy: sandbox.NotReady,
          fits: fn() { sandbox.fits(driver, name:, asked:) },
          replaced: fn() { replaced(driver, name) },
          start: fn(allowed) { sandbox.start(driver, name:, allowed:, asked:) },
        )
      },
      stop: sandbox.stop(driver, _),
      remove: sandbox.remove(driver, _),
      state: sandbox.state(driver, _),
      run: fn(name, command, seconds, allowance) {
        use asked <- result.try(sandbox.resolve(
          config.offered,
          image: allowance.image,
          size: allowance.size,
        ))
        hosts.with_fitting(
          book,
          name,
          allowance.hosts,
          // The command did not run, as for a sandbox that does not.
          busy: sandbox.NotRunning,
          fits: fn() { sandbox.fits(driver, name:, asked:) },
          give: fn(allowed) { sandbox.allow(driver, name:, allowed:) },
          work: fn() { sandbox.run(driver, name:, command:, seconds:) },
        )
      },
      token: config.token,
      hub_url: config.hub_url,
    )
  let http =
    wisp_mist.handler(router.handle(_, context), wisp.random_string(64))
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  let report = fn(name, host) {
    report.refused(config.hub_url, config.token, name, host)
  }
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(hosts.supervised(book))
  |> supervisor.add(idle)
  |> supervisor.add(mist.supervised(http))
  |> supervisor.add(denials.supervised(sandbox.denials(driver, _), report))
  |> with_gate(config, driver, book, report)
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(string.inspect)
}

/// Whether a start makes the sandbox anew, whatever it was made with.
fn replaced(driver: sandbox.Driver, name: String) -> Bool {
  case sandbox.state(driver, name:) {
    Ok(sandbox.Absent) | Ok(sandbox.Broken) -> True
    Ok(sandbox.Running) | Ok(sandbox.Changing) | Ok(sandbox.Stopped) -> False
    // The refusal of the look before stands.
    Error(_) -> False
  }
}

/// On Kubernetes the launcher is the proxy of the sandboxes. OpenShell has a
/// proxy of its own in each of them.
fn with_gate(
  tree: supervisor.Builder,
  config: Config,
  driver: sandbox.Driver,
  book: hosts.Book,
  report: fn(String, String) -> Result(Nil, Nil),
) -> supervisor.Builder {
  case config.driver {
    config.OpenShell(..) -> tree
    config.Kubernetes(
      proxy_port:,
      upstream_host:,
      upstream_port:,
      hosts: ceiling,
      ..,
    ) -> {
      let queue = refusals.new()
      let rules =
        gate.Rules(
          caller: fn(address) {
            case sandbox.at(driver, address:) {
              Ok(Some(name)) -> Ok(name)
              Ok(None) | Error(_) -> {
                wisp.log_warning("proxy: unknown caller " <> address)
                Error(Nil)
              }
            }
          },
          // One that no operation has named since the start has no list.
          may: fn(name, host) {
            case hosts.current(book, name) {
              Ok(allowed) -> sandbox.may_reach(ceiling, allowed, host)
              Error(Nil) -> False
            }
          },
          refused: fn(name, what) { refusals.add(queue, name, what) },
        )
      let upstream = gate.Upstream(upstream_host, upstream_port)
      tree
      |> supervisor.add(refusals.supervised(queue, report))
      |> supervisor.add(gate.supervised(
        rules,
        upstream,
        bind: config.bind,
        listen: proxy_port,
      ))
    }
  }
}

fn log_idle(idle: sandbox.Idle) -> Nil {
  case idle {
    sandbox.IdleStopped(name:) ->
      wisp.log_info("sandbox " <> name <> " stopped: nobody used it")
    sandbox.IdleNotStopped(name:, refusal:) ->
      wisp.log_error(
        "idle sandbox " <> name <> " not stopped: " <> string.inspect(refusal),
      )
    sandbox.IdleUnknown(refusal:) ->
      wisp.log_error("idle sandboxes not stopped: " <> string.inspect(refusal))
  }
}

fn driver(config: Config) -> Result(sandbox.Driver, String) {
  let config.Config(image:, memory_mb:, cpus:, ..) = config
  case config.driver {
    config.OpenShell(host:, port:, certificates:, hosts:) ->
      sandbox.openshell(
        host:,
        port:,
        certificates:,
        image:,
        memory_mb:,
        cpus:,
        hosts:,
      )
    config.Kubernetes(
      host:,
      port:,
      account:,
      namespace:,
      disk_gb:,
      placement:,
      storage_class:,
      proxy_host:,
      proxy_port:,
      ..,
    ) ->
      Ok(sandbox.kubernetes(
        host:,
        port:,
        account:,
        namespace:,
        image:,
        memory_mb:,
        cpus:,
        disk_gb:,
        placement:,
        storage_class:,
        proxy_host:,
        proxy_port:,
      ))
  }
}
