//// Which of several launchers works. Only one may: it alone knows which
//// commands run and which hosts each sandbox may reach. The others wait and
//// take its place when it is gone.
////
//// A launcher that cannot renew in time ends before another may take over, so
//// two never work at once unless a machine stands still for longer than that.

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
  Held(releases: Subject(Subject(Nil)))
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
  let #(seen, before) = wait(stand, None)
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
  Held(releases)
}

/// Hands the lease over, so that nobody waits for its end.
pub fn release(held: Held) -> Nil {
  let done = process.new_subject()
  process.send(held.releases, done)
  let _ = process.receive(done, release_ms)
  Nil
}

/// Gives the lease, and who held it before.
fn wait(stand: Stand, unchanged: Option(#(Seen, Int))) -> #(Seen, String) {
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
          case stand.cluster.write(found, stand.pod) {
            Ok(seen) -> #(seen, holder)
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
  Release(done: Subject(Nil))
}

/// A renewal may hang, so another process than the one that renews counts the
/// time.
fn watch(
  stand: Stand,
  seen: Seen,
  releases: Subject(Subject(Nil)),
  lost: fn() -> Nil,
) -> Nil {
  let news = process.new_subject()
  let renewing = process.spawn(fn() { renew(stand, seen, news) })
  let events =
    process.new_selector()
    |> process.select(news)
    |> process.select_map(releases, Release)
  case last_event(events, stand.pace.give_up_ms, ffi.monotonic_ms()) {
    Some(done) -> {
      process.unlink(renewing)
      process.kill(renewing)
      mark(stand, stand.pod, False)
      let_go(stand)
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
) -> Option(Subject(Nil)) {
  let left = int.max(0, renewed + give_up_ms - ffi.monotonic_ms())
  case process.selector_receive(events, left) {
    Ok(Renewed(at:)) -> last_event(events, give_up_ms, at)
    Ok(Release(done:)) -> Some(done)
    Ok(Taken) | Error(Nil) -> None
  }
}

fn renew(stand: Stand, seen: Seen, news: Subject(Event)) -> Nil {
  process.sleep(stand.pace.every_ms)
  let began = ffi.monotonic_ms()
  case stand.cluster.write(Some(seen), stand.pod) {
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
fn let_go(stand: Stand) -> Nil {
  case stand.cluster.read() {
    Ok(Some(found)) if found.holder == stand.pod ->
      case stand.cluster.write(Some(found), "") {
        Ok(_) -> Nil
        Error(_) -> let_go_again(stand)
      }
    Ok(_) -> Nil
    Error(_) -> let_go_again(stand)
  }
}

fn let_go_again(stand: Stand) -> Nil {
  process.sleep(stand.pace.every_ms)
  let_go(stand)
}
