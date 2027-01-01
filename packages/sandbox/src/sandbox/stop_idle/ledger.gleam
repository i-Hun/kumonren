//// Who needs which sandbox, and until when. Pure: the caller brings the clock,
//// in milliseconds that never go back.

import gleam/dict.{type Dict}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/domain.{type Name}

/// The books of one launcher, which it loses with a restart.
pub opaque type Ledger {
  Ledger(
    idle_ms: Int,
    opened: Int,
    /// The latest end of a command that was sent before this ledger existed.
    inherited: Int,
    next: Int,
    sandboxes: Dict(Name, Usage),
    stopping: Option(Name),
    /// Another launcher works now, so no sandbox is claimed any more.
    retired: Bool,
  )
}

type Usage {
  Usage(
    needed: Int,
    /// The commands without a known end, each with its latest possible one.
    open: Dict(Int, Int),
  )
}

/// Why no command may begin.
pub type NoEntry {
  BeingStopped(Name)
}

/// Why a sandbox may not be stopped.
pub type NotIdle {
  NeededUntil(ms: Int)
  Retired
}

/// Stands for all commands of a sandbox that an earlier launcher may have left.
const inherited_command = 0

/// Until `longest_ms` have passed, every sandbox may still run a command of an
/// earlier launcher.
pub fn new(
  idle_ms idle_ms: Int,
  longest_ms longest_ms: Int,
  now now: Int,
) -> Ledger {
  Ledger(
    idle_ms:,
    opened: now,
    inherited: now + longest_ms,
    next: inherited_command + 1,
    sandboxes: dict.new(),
    stopping: None,
    retired: False,
  )
}

/// Somebody needs the sandbox at least until this time.
pub fn need(ledger: Ledger, name: Name, until until: Int) -> Ledger {
  let usage = usage(ledger, name)
  put(ledger, name, Usage(..usage, needed: int.max(usage.needed, until)))
}

/// A sandbox that has to start runs no command of an earlier launcher. It may
/// run ours: another caller can be faster.
pub fn starting(ledger: Ledger, name: Name, until until: Int) -> Ledger {
  let usage = usage(ledger, name)
  let open = dict.delete(usage.open, inherited_command)
  need(put(ledger, name, Usage(..usage, open:)), name, until:)
}

/// Counts a command in, or refuses it because the sandbox is being stopped. The
/// number is for `finish`. Without it the command counts until `latest`.
pub fn begin(
  ledger: Ledger,
  name: Name,
  latest latest: Int,
) -> Result(#(Ledger, Int), NoEntry) {
  case is_stopping(ledger, name) {
    True -> Error(BeingStopped(name))
    False -> {
      let usage = usage(ledger, name)
      let open = dict.insert(usage.open, ledger.next, latest)
      let counted = put(ledger, name, Usage(..usage, open:))
      Ok(#(Ledger(..counted, next: ledger.next + 1), ledger.next))
    }
  }
}

/// The command with this number has ended, so the idle time begins now.
pub fn finish(ledger: Ledger, name: Name, number: Int, now now: Int) -> Ledger {
  let usage = usage(ledger, name)
  // The command ran, so what was reserved for a start is not needed.
  put(ledger, name, Usage(needed: now, open: dict.delete(usage.open, number)))
}

/// Takes the sandbox for a stop if nobody has needed it for long enough. Until
/// `release` it lets no command in.
pub fn claim(
  ledger: Ledger,
  name: Name,
  now now: Int,
) -> Result(Ledger, NotIdle) {
  let idle = fn(usage) { needed_until(usage) + ledger.idle_ms <= now }
  let usage = usage(ledger, name)
  case ledger.retired, idle(usage) {
    True, _ -> Error(Retired)
    False, False -> Error(NeededUntil(needed_until(usage)))
    False, True ->
      Ok(Ledger(..ledger, sandboxes: kept(ledger, idle), stopping: Some(name)))
  }
}

/// The ledger must not grow for ever. It forgets idle sandboxes as soon as one
/// that it does not know counts as idle too, so that changes no answer.
fn kept(ledger: Ledger, idle: fn(Usage) -> Bool) -> Dict(Name, Usage) {
  case idle(unknown(ledger)) {
    False -> ledger.sandboxes
    True -> dict.filter(ledger.sandboxes, fn(_, usage) { !idle(usage) })
  }
}

/// The stop was made or failed. Commands are let in again.
pub fn release(ledger: Ledger) -> Ledger {
  Ledger(..ledger, stopping: None)
}

/// No stop begins after this. One that was claimed before goes on.
pub fn retire(ledger: Ledger) -> Ledger {
  Ledger(..ledger, retired: True)
}

/// Whether any sandbox is claimed for a stop at this moment.
pub fn is_busy(ledger: Ledger) -> Bool {
  option.is_some(ledger.stopping)
}

/// Whether the sandbox is claimed for a stop at this moment.
pub fn is_stopping(ledger: Ledger, name: Name) -> Bool {
  ledger.stopping == Some(name)
}

fn needed_until(usage: Usage) -> Int {
  use latest, _, end <- dict.fold(usage.open, usage.needed)
  int.max(latest, end)
}

fn usage(ledger: Ledger, name: Name) -> Usage {
  dict.get(ledger.sandboxes, name) |> result.unwrap(unknown(ledger))
}

fn unknown(ledger: Ledger) -> Usage {
  Usage(
    needed: ledger.opened,
    open: dict.from_list([#(inherited_command, ledger.inherited)]),
  )
}

fn put(ledger: Ledger, name: Name, usage: Usage) -> Ledger {
  Ledger(..ledger, sandboxes: dict.insert(ledger.sandboxes, name, usage))
}
