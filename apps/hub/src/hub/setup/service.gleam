//// The live dependencies of the personal installation routes.

import ffi
import gleam/erlang/process
import gleam/option.{type Option}
import gleam/result
import hub/config
import hub/langfuse
import hub/setup/flow.{type Setup}
import installation
import model_probe
import models
import pog

pub type Dependencies {
  Dependencies(
    setting: fn(String) -> Option(String),
    setup: fn(pog.Connection, installation.Seals) -> Setup,
  )
}

/// How long the answer of a save has to leave before the hub ends.
const restart_after_ms = 500

pub fn live(get: fn(String) -> Option(String)) -> Dependencies {
  Dependencies(setting: get, setup: fn(database, seals) {
    backed_by(database, get, seals)
  })
}

fn backed_by(
  database: pog.Connection,
  get: fn(String) -> Option(String),
  seals: installation.Seals,
) -> Setup {
  flow.Setup(
    environment: get,
    load: fn() {
      installation.load(database, seals)
      |> result.map(fn(stored) {
        flow.Stored(
          values: stored.values,
          closed: stored.closed,
          revision: stored.revision,
          applied: stored.applied,
        )
      })
      |> result.replace_error(flow.StoreDown)
    },
    store: fn(values) {
      installation.save(database, seals, replaced: [], values:)
      |> result.replace_error(flow.StoreDown)
    },
    store_checked: fn(revision, replaced, values) {
      installation.save_if_current(
        database,
        seals,
        revision:,
        replaced:,
        values:,
      )
      |> result.map_error(fn(failure) {
        case failure {
          installation.Changed -> flow.StoreChanged
          installation.NotAllowed(_)
          | installation.NotSealed
          | installation.Unavailable
          | installation.Broken(_) -> flow.StoreFailed
        }
      })
    },
    probe: fn(found: config.Config) {
      model_probe.ask(
        found.provider,
        found.model,
        max_output_tokens: models.max_output_tokens(found.route),
      )
    },
    probe_langfuse: langfuse.check,
    // Compose of the installation starts the hub again.
    restart: fn() {
      process.spawn_unlinked(fn() {
        process.sleep(restart_after_ms)
        ffi.halt(0)
      })
      Nil
    },
  )
}
