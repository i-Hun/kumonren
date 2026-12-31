//// Which of several launchers works. Only one may: it alone knows which
//// commands run and which hosts each sandbox may reach. The others wait and
//// take its place when it is gone.
////
//// A launcher that cannot renew in time ends before another may take over, so
//// two never work at once unless a machine stands still for longer than that.
//// One that stops may still have work of its own to end, and leaves a note about
//// it to the next one.

import ffi
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/option.{type Option, None, Some}
import sandbox/kubernetes/api
import sandbox/kubernetes/lease.{type Cluster, type Seen}

/// After so long without a renewal the lease is free.
const lease_seconds = 15

/// `free_ms` is how long others wait, `give_up_ms` how long the holder goes on
/// without a renewal, `every_ms` the pause between two looks or renewals.
pub type Pace {
  Pace(free_ms: Int, give_up_ms: Int, every_ms: Int)
}

const pace = Pace(free_ms: 15_000, give_up_ms: 10_000, every_ms: 2000)

/// A stop does not wait longer for the cluster.
const release_ms = 10_000

/// The right to work, held by this launcher.
pub opaque type Held {
  Held(releases: Subject(Released), note: String)
}

/// Done, and how to get the note for the next holder.
type Released {
  Released(done: Subject(Nil), note: fn() -> String)
}

/// One launcher in the election.
pub opaque type Stand {
  Stand(cluster: Cluster, pod: String, pace: Pace)
}

/// `pod` is the name of the own pod. `now` gives the time as RFC 3339.
pub fn stand(
  host host: String,
  port port: Int,
  account account: String,
  namespace namespace: String,
  lease lease: String,
  pod pod: String,
  now now: fn() -> String,
) -> Stand {
  let api = api.Api(host:, port:, account:, namespace:)
  Stand(lease.cluster(api, lease, lease_seconds, now), pod, pace)
}

pub fn over(cluster: Cluster, pod: String, pace: Pace) -> Stand {
  Stand(cluster:, pod:, pace:)
}

/// Takes away the label that a crash of this launcher may have left on its pod.
/// Until then it must not count as ready.
pub fn retire(stand: Stand) -> Nil {
  mark(stand, stand.pod, False)
}

/// Returns when this launcher holds the lease and the Service leads to it. Then
/// a linked process renews it. `lost` is called when somebody else may have it:
/// it has to end the launcher at once.
pub fn win(stand: Stand, lost: fn() -> Nil) -> Held {
  let #(seen, found) = wait(stand, None)
  let #(before, note) = case found {
    Some(found) -> #(found.holder, found.note)
    None -> #("", "")
  }
  let started = process.new_subject()
  process.spawn(fn() {
    let releases = process.new_subject()
    process.send(started, releases)
    watch(stand, seen, releases, lost)
  })
  let releases = process.receive_forever(started)
  case before == "" || before == stand.pod {
    True -> Nil
    // A pod whose node is gone cannot do it itself.
    False -> mark(stand, before, False)
  }
  mark(stand, stand.pod, True)
  Held(releases, note)
}

/// What the launcher before this one left on its stop, or nothing.
pub fn note(held: Held) -> String {
  held.note
}

/// Hands the lease over, so that nobody waits for its end. The note is asked for
/// when the Service no longer leads here.
pub fn release(held: Held, note: fn() -> String) -> Nil {
  let done = process.new_subject()
  process.send(held.releases, Released(done, note))
  let _ = process.receive(done, release_ms)
  Nil
}

/// Gives the lease, and what it was before.
fn wait(
  stand: Stand,
  unchanged: Option(#(Seen, Int)),
) -> #(Seen, Option(Seen)) {
  let again = fn(unchanged) {
    process.sleep(stand.pace.every_ms)
    wait(stand, unchanged)
  }
  case stand.cluster.read() {
    Error(_) -> again(unchanged)
    Ok(found) -> {
      let now = ffi.monotonic_ms()
      // Only the own clock counts, from the moment of the first look.
      let since = case unchanged, found {
        Some(#(seen, since)), Some(found) if seen == found -> since
        _, _ -> now
      }
      let holder = case found {
        Some(seen) -> seen.holder
        None -> ""
      }
      let free =
        holder == "" || holder == stand.pod || now - since >= stand.pace.free_ms
      let next = option.map(found, fn(found) { #(found, since) })
      case free {
        False -> again(next)
        True ->
          case stand.cluster.write(found, stand.pod, "") {
            Ok(seen) -> #(seen, found)
            Error(_) -> again(next)
          }
      }
    }
  }
}

fn mark(stand: Stand, pod: String, active: Bool) -> Nil {
  case stand.cluster.mark(pod, active) {
    Ok(Nil) -> Nil
    Error(_) -> {
      process.sleep(stand.pace.every_ms)
      mark(stand, pod, active)
    }
  }
}

type Event {
  /// Written by a request that began at this moment.
  Renewed(at: Int)
  Taken
  Release(Released)
}

/// A renewal may hang, so another process than the one that renews counts the
/// time.
fn watch(
  stand: Stand,
  seen: Seen,
  releases: Subject(Released),
  lost: fn() -> Nil,
) -> Nil {
  let news = process.new_subject()
  let renewing = process.spawn(fn() { renew(stand, seen, news) })
  let events =
    process.new_selector()
    |> process.select(news)
    |> process.select_map(releases, Release)
  case last_event(events, stand.pace.give_up_ms, ffi.monotonic_ms()) {
    Some(Released(done:, note:)) -> {
      process.unlink(renewing)
      process.kill(renewing)
      mark(stand, stand.pod, False)
      let_go(stand, note())
      process.send(done, Nil)
    }
    None -> lost()
  }
}

/// Who asked for a release, or nobody when the lease is lost.
fn last_event(
  events: process.Selector(Event),
  give_up_ms: Int,
  renewed: Int,
) -> Option(Released) {
  let left = int.max(0, renewed + give_up_ms - ffi.monotonic_ms())
  case process.selector_receive(events, left) {
    Ok(Renewed(at:)) -> last_event(events, give_up_ms, at)
    Ok(Release(released)) -> Some(released)
    Ok(Taken) | Error(Nil) -> None
  }
}

fn renew(stand: Stand, seen: Seen, news: Subject(Event)) -> Nil {
  process.sleep(stand.pace.every_ms)
  let began = ffi.monotonic_ms()
  case stand.cluster.write(Some(seen), stand.pod, "") {
    Ok(seen) -> {
      process.send(news, Renewed(began))
      renew(stand, seen, news)
    }
    // Perhaps an earlier write came through without its answer.
    Error(_) ->
      case stand.cluster.read() {
        Ok(Some(found)) if found.holder == stand.pod -> renew(stand, found, news)
        Ok(_) -> process.send(news, Taken)
        Error(_) -> renew(stand, seen, news)
      }
  }
}

/// A renewal on its way makes the first try fail.
fn let_go(stand: Stand, note: String) -> Nil {
  case stand.cluster.read() {
    Ok(Some(found)) if found.holder == stand.pod ->
      case stand.cluster.write(Some(found), "", note) {
        Ok(_) -> Nil
        Error(_) -> let_go_again(stand, note)
      }
    Ok(_) -> Nil
    Error(_) -> let_go_again(stand, note)
  }
}

fn let_go_again(stand: Stand, note: String) -> Nil {
  process.sleep(stand.pace.every_ms)
  let_go(stand, note)
}
