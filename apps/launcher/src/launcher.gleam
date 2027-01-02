//// Starts sandboxes and runs commands in them. Only it may ask for one, from
//// Docker, whose socket it holds, or from Kubernetes. So it offers little and
//// takes no image, limit or path from a caller, and of the network only a list
//// that narrows the one of the operator. What a sandbox was refused goes into its
//// own log and into the action log of the hub. Of several launchers one works,
//// see `launcher/replicas`. The same program is the gate of Docker, see
//// `start_gate`.

import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import launcher/asked
import launcher/config.{type Config}
import launcher/gate
import launcher/gate_rules
import launcher/hosts
import launcher/observe
import launcher/operation
import launcher/replicas
import launcher/router.{Context}
import launcher/rule
import launcher/ways
import metrics
import mist
import sandbox
import sandbox_diagnostics
import wisp
import wisp/wisp_mist

/// Why the launcher did not start.
type StartFailure {
  InvalidConfig(config.ConfigError)
  NotSupervised(actor.StartError)
  NotStanding(replicas.Failure)
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    InvalidConfig(error) -> config.describe(error)
    NotSupervised(error) -> string.inspect(error)
    NotStanding(failure) -> replicas.failure_to_string(failure)
  }
}

/// Serves until the process is killed. It panics when it cannot start.
pub fn main() -> Nil {
  wisp.configure_logger()
  let started =
    config.load()
    |> result.map_error(InvalidConfig)
    |> result.try(fn(role) {
      case role {
        config.Launcher(config) -> start(config)
        config.Apart(gate) -> start_gate(gate)
      }
    })
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(failure) ->
      panic as { "launcher did not start: " <> start_failure_to_string(failure) }
  }
}

fn start(config: Config) -> Result(Nil, StartFailure) {
  // Before the idle watch, so that its stops keep the instance too.
  let #(driver, history, instances) =
    sandbox_diagnostics.remembering(driver(config))
  let #(driver, idle, retire) =
    sandbox.stop_idle(
      driver,
      after_seconds: config.idle_seconds,
      report: log_idle,
    )
  let tally = metrics.tally()
  // Taken by the one launcher that works. One that waits is ready to take over.
  let working = process.new_name("launcher_working")
  let book = hosts.new()
  let ceiling = case config.driver {
    config.Docker(hosts:, ..) | config.Kubernetes(hosts:, ..) -> hosts
    config.Ssh(..) -> []
  }
  let queues = ways.queues()
  let rules = ways.rules(driver, ceiling, book, queues)
  let command_scope = fn(name, allowance: operation.Allowance, work) {
    use asked <- result.try(asked.resolve(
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
      work: fn() { work(book, ceiling) },
    )
  }
  let context =
    Context(
      start: fn(name, allowance) {
        use asked <- result.try(asked.resolve(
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
      diagnose: fn(name) {
        sandbox_diagnostics.read(driver, history, name:)
        |> result.map(sandbox_diagnostics.to_json)
      },
      run: fn(name, command, seconds, allowance, review) {
        use book, ceiling <- command_scope(name, allowance)
        use output <- result.try(sandbox.run(driver, name:, command:, seconds:))
        review(output, book, ceiling)
      },
      resume: fn(name, allowance, work) {
        case ceiling {
          [] -> Error(sandbox.InvalidCommand)
          [_, ..] -> command_scope(name, allowance, work)
        }
      },
      // A look must not replace the hosts of a background process with the
      // administrator's unrestricted allowance.
      look: fn(name, command, seconds) {
        sandbox.run(driver, name:, command:, seconds:)
      },
      // For any name. A failed probe is no failed operation: not counted.
      ready: fn() { sandbox.state(driver, "ready") |> result.replace(Nil) },
      counted: replicas.counted(tally, _),
      token: config.token,
      hub_url: config.hub_url,
      gate: case config.driver {
        config.Docker(gate_token:, ..) ->
          Some(gate_rules.Door(gate_token, rules))
        config.Kubernetes(..) | config.Ssh(..) -> None
      },
    )
    |> observe.counted(tally)
  let listener = fn(tree) {
    case config.metrics_port {
      Some(port) ->
        supervisor.add(
          tree,
          metrics.listener(
            bind: config.bind,
            port:,
            collect: fn() {
              observe.families(sandbox.awake(driver), metrics.read(tally))
            },
            // The same question as `/readyz` of the API.
            ready: fn() {
              process.named(working) == Error(Nil)
              || result.is_ok(context.ready())
            },
          ),
        )
      None -> tree
    }
  }
  let http =
    wisp_mist.handler(
      fn(request) {
        use <- replicas.counted(tally)
        router.handle(request, context)
      },
      wisp.random_string(64),
    )
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  use handed <- result.try(
    replicas.stand(config, tally, listener, working, book, retire)
    |> result.map_error(NotStanding),
  )
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(hosts.supervised(book, handed))
  |> supervisor.add(instances)
  |> supervisor.add(idle)
  |> supervisor.add(mist.supervised(http))
  |> ways.supervised(config, queues)
  |> with_gate(config, rules)
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(NotSupervised)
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

/// On Kubernetes the launcher is the proxy of the sandboxes. On Docker it owns
/// the computer, so the traffic of sandboxes goes elsewhere.
fn with_gate(
  tree: supervisor.Builder,
  config: Config,
  rules: rule.Rules,
) -> supervisor.Builder {
  case config.driver {
    config.Docker(..) | config.Ssh(..) -> tree
    config.Kubernetes(
      proxy_port:,
      upstream_host:,
      upstream_port:,
      private_upstream_host:,
      ..,
    ) -> {
      let upstream = gate.Upstream(_, upstream_port)
      let private = option.map(private_upstream_host, upstream)
      tree
      |> supervisor.add(gate.supervised(
        rules,
        gate.Upstreams(upstream(upstream_host), private:),
        gate.limits,
        bind: config.bind,
        listen: proxy_port,
      ))
    }
  }
}

/// The gate alone, on Docker. It holds nothing but the token of its questions.
fn start_gate(config: config.Gate) -> Result(Nil, StartFailure) {
  let config.Gate(launcher_url:, token:, bind:, port:, ..) = config
  let upstream = gate.Upstream(_, config.upstream_port)
  let rules = gate_rules.of_launcher(launcher_url, token, wisp.log_warning)
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(gate.supervised(
    rules,
    gate.Upstreams(
      public: upstream(config.upstream_host),
      private: option.map(config.private_upstream_host, upstream),
    ),
    gate.Limits(..gate.limits, answer_ms: 1000),
    bind:,
    listen: port,
  ))
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(NotSupervised)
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

fn driver(config: Config) -> sandbox.Driver {
  let config.Config(image:, memory_mb:, cpus:, ..) = config
  case config.driver {
    config.Ssh(host:, port:, user:, keys:, host_key:, root:) ->
      sandbox.ssh(host:, port:, user:, keys:, host_key:, root:)
    config.Docker(socket:, installation:, gate:, gate_port:, runtime:, ..) ->
      sandbox.docker(
        socket:,
        installation:,
        image:,
        memory_mb:,
        cpus:,
        gate:,
        gate_port:,
        runtime:,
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
      sandbox.kubernetes(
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
      )
  }
}
