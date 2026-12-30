//// One call with a BEAM-owned port, short roster leases and two bounded
//// exchanges. The room stays responsive while paid media requests finish.

import ffi
import ffi_worker
import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/port.{type Port}
import gleam/erlang/process.{type Pid, type Selector, type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/calls/api.{type Roster}
import hub/mattermost/calls/exchange.{
  type Call, type Lease, type Receipt, type Speaker,
}
import hub/mattermost/calls/policy
import hub/mattermost/calls/stop
import hub/mattermost/calls/transport
import hub/mattermost/shared_intake
import hub/message_intake

const refresh_ms = 1500

const call_ms = 900_000

const exchange_ms = 90_000

pub type Control {
  Stop(user: String)
}

pub type Incoming {
  RoomEvent(Event)
  Written(Control)
  StopChecked(stop.Decision)
}

pub type Event {
  Worker(transport.Event)
  Transcript(key: String, words: Result(String, exchange.Refused))
  Sound(key: String, sound: Result(BitArray, exchange.Refused))
  OwnerEnded
}

type Stage {
  Recording
  Waiting(Receipt)
  Synthesizing
}

type Job {
  Job(speaker: Speaker, stage: Stage, until: Int)
}

type Room {
  Room(
    context: Context,
    bot: Mattermost,
    call: Call,
    link: Port,
    lease: Lease,
    selector: Selector(Incoming),
    events: Subject(Event),
    checker: stop.Checker,
    connection: String,
    roster: Roster,
    jobs: Dict(String, Job),
    playing: Option(Speaker),
    refresh_at: Int,
    ends_at: Int,
  )
}

pub fn run(
  context: Context,
  bot: Mattermost,
  call: Call,
  path: String,
  control: Subject(Control),
  owner: Pid,
) -> Result(Nil, exchange.Refused) {
  use port <- result.try(
    transport.start(path, call) |> result.replace_error(exchange.Refused),
  )
  let events = process.new_subject()
  let gate = ffi_worker.gate()
  let owner_monitor = process.monitor(owner)
  let deadline = ffi.monotonic_ms() + 22_000
  let snapshot = fn() { exchange.snapshot(context, call) }
  let ready = {
    use check <- result.try(stop.start(call.requester, snapshot))
    let selector =
      process.new_selector()
      |> process.select_map(events, RoomEvent)
      |> process.select_map(control, Written)
      |> process.select_specific_monitor(owner_monitor, fn(_) {
        RoomEvent(OwnerEnded)
      })
      |> ffi_worker.listen(port, fn(event) {
        RoomEvent(Worker(transport.decode(event)))
      })
      |> stop.listen(check, StopChecked)
    let joined = {
      use #(connection, checker) <- result.try(await_ready(
        selector,
        check,
        deadline,
      ))
      use roster <- result.try(snapshot())
      use <- bool.guard(
        !exchange.connected(roster, call, connection),
        Error(exchange.Refused),
      )
      let now = ffi.monotonic_ms()
      let lease = exchange.Lease(owner, gate, port, connection, now + call_ms)
      loop(Room(
        context:,
        bot:,
        call:,
        link: port,
        lease:,
        selector:,
        events:,
        checker:,
        connection:,
        roster:,
        jobs: dict.new(),
        playing: None,
        refresh_at: now,
        ends_at: now + call_ms,
      ))
      Ok(Nil)
    }
    stop.close(check)
    joined
  }
  ffi_worker.close(gate)
  transport.leave(port)
  process.demonitor_process(owner_monitor)
  ready
}

pub fn await_ready(
  selector: Selector(Incoming),
  checker: stop.Checker,
  deadline: Int,
) -> Result(#(String, stop.Checker), exchange.Refused) {
  use #(event, checker) <- result.try(receive_event(selector, checker, deadline))
  case event {
    Some(Worker(transport.Ready(connection))) -> {
      use <- bool.guard(ffi.monotonic_ms() >= deadline, Error(exchange.Refused))
      Ok(#(connection, checker))
    }
    Some(Worker(transport.Closed))
    | Some(Worker(transport.Invalid))
    | Some(Worker(transport.Played))
    | Some(Worker(transport.Heard(..)))
    | Some(Transcript(..))
    | Some(Sound(..))
    | Some(OwnerEnded)
    | None -> Error(exchange.Refused)
  }
}

// Carry the checker across Ready so a pending stop still reaches this room.
pub fn receive_event(
  selector: Selector(Incoming),
  checker: stop.Checker,
  deadline: Int,
) -> Result(#(Option(Event), stop.Checker), exchange.Refused) {
  let remaining = deadline - ffi.monotonic_ms()
  use <- bool.guard(remaining <= 0, Ok(#(None, checker)))
  case process.selector_receive(selector, remaining) {
    Ok(RoomEvent(event)) -> Ok(#(Some(event), checker))
    Ok(Written(Stop(user))) -> {
      use checker <- result.try(stop.request(checker, user))
      receive_event(selector, checker, deadline)
    }
    Ok(StopChecked(decision)) -> {
      use checker <- result.try(stop.resolve(checker, decision))
      receive_event(selector, checker, deadline)
    }
    Error(Nil) -> Ok(#(None, checker))
  }
}

fn loop(room: Room) -> Nil {
  let now = ffi.monotonic_ms()
  case now >= room.ends_at {
    True -> finish(room)
    False if now >= room.refresh_at -> {
      case refresh(room, now) {
        Ok(room) -> loop(room)
        Error(_) -> finish(room)
      }
    }
    False -> {
      case receive_event(room.selector, room.checker, room.refresh_at) {
        Error(exchange.Refused) -> finish(room)
        Ok(#(None, checker)) -> loop(Room(..room, checker:))
        Ok(#(Some(event), checker)) ->
          case on_event(Room(..room, checker:), event) {
            Ok(next) -> loop(next)
            Error(_) -> finish(room)
          }
      }
    }
  }
}

fn refresh(room: Room, now: Int) -> Result(Room, exchange.Refused) {
  use roster <- result.try(exchange.snapshot(room.context, room.call))
  use <- bool.guard(
    !exchange.connected(roster, room.call, room.connection),
    Error(exchange.Refused),
  )
  let permits =
    list.filter_map(roster.participants, fn(member) {
      use speaker <- result.try(exchange.identify(
        room.bot,
        roster,
        member.session,
      ))
      use <- bool.guard(
        case room.playing {
          Some(playing) -> playing.track == member.session && playing != speaker
          None -> False
        }
          || shared_intake.may_start(room.context, speaker.person) != Ok(True),
        Error(exchange.Refused),
      )
      Ok(member.session)
    })
  use _ <- result.try(
    transport.allow(room.link, permits)
    |> result.replace_error(exchange.Refused),
  )
  // A removed permit revokes the worker's playback, not the room. Keep it
  // busy until the worker has muted and acknowledged that playback ended.
  let room = Room(..room, roster:, refresh_at: now + refresh_ms)
  room.jobs
  |> dict.to_list
  |> list.fold(room, fn(room, item) {
    let #(key, job) = item
    case live(room, job.speaker) && now < job.until {
      False -> {
        cancel(room, job)
        drop(room, key)
      }
      True -> advance(room, key, job)
    }
  })
  |> Ok
}

fn on_event(room: Room, event: Event) -> Result(Room, exchange.Refused) {
  case event {
    OwnerEnded | Worker(transport.Closed) -> Error(exchange.Refused)
    Worker(transport.Played) -> Ok(Room(..room, playing: None))
    Worker(transport.Invalid) | Worker(transport.Ready(_)) -> Ok(room)
    Worker(transport.Heard(track, wav)) -> Ok(hear(room, track, wav))
    Transcript(key, words) -> {
      let queued = {
        use job <- result.try(
          dict.get(room.jobs, key) |> result.replace_error(exchange.Refused),
        )
        use words <- result.try(words)
        use <- bool.guard(job.stage != Recording, Error(exchange.Refused))
        let current = current(room, job.speaker, job.until)
        use receipt <- result.map(exchange.queue(
          room.context,
          room.call,
          job.speaker,
          words,
          current,
        ))
        keep(room, key, Job(..job, stage: Waiting(receipt)))
      }
      case queued {
        Ok(room) -> Ok(room)
        Error(exchange.Refused) -> Ok(drop(room, key))
      }
    }
    Sound(key, sound) -> {
      let next = drop(room, key)
      let to_play = {
        use job <- result.try(
          dict.get(room.jobs, key) |> result.replace_error(exchange.Refused),
        )
        use sound <- result.try(sound)
        let allowed = current(room, job.speaker, job.until)
        use <- bool.guard(
          room.playing != None || job.stage != Synthesizing || !allowed(),
          Error(exchange.Refused),
        )
        Ok(#(job.speaker, sound))
      }
      case to_play {
        Error(exchange.Refused) -> Ok(next)
        Ok(#(speaker, sound)) -> {
          use _ <- result.map(
            transport.play(room.link, speaker.track, sound)
            |> result.replace_error(exchange.Refused),
          )
          Room(..next, playing: Some(speaker))
        }
      }
    }
  }
}

fn hear(room: Room, track: String, wav: BitArray) -> Room {
  use <- bool.guard(room.playing != None || dict.size(room.jobs) >= 2, room)
  case exchange.identify(room.bot, room.roster, track) {
    Error(exchange.Refused) -> room
    Ok(speaker) -> {
      use <- bool.guard(
        list.any(dict.values(room.jobs), fn(job) {
          job.speaker.person == speaker.person
        }),
        room,
      )
      let key = message_intake.new_turn_id()
      let until = ffi.monotonic_ms() + exchange_ms
      let current = current(room, speaker, until)
      let context = room.context
      let events = room.events
      let _ =
        process.spawn_unlinked(fn() {
          let words = exchange.transcribe(context, speaker, wav, current)
          process.send(events, Transcript(key, words))
        })
      keep(room, key, Job(speaker, Recording, until))
    }
  }
}

fn advance(room: Room, key: String, job: Job) -> Room {
  case job.stage {
    Waiting(receipt) ->
      case exchange.outcome(room.context, receipt) {
        policy.Pending -> room
        policy.Silent -> drop(room, key)
        policy.Answered(turn, text) -> {
          use <- bool.guard(
            room.playing != None
              || list.any(dict.values(room.jobs), fn(other) {
              other.stage == Synthesizing
            }),
            room,
          )
          let speaker = job.speaker
          let current = current(room, speaker, job.until)
          let context = room.context
          let events = room.events
          let _ =
            process.spawn_unlinked(fn() {
              let sound = exchange.say(context, speaker, turn, text, current)
              process.send(events, Sound(key, sound))
            })
          keep(room, key, Job(..job, stage: Synthesizing))
        }
      }
    Recording | Synthesizing -> room
  }
}

fn current(room: Room, speaker: Speaker, until: Int) -> fn() -> Bool {
  let Room(context:, bot:, call:, lease:, ..) = room
  let lease = exchange.Lease(..lease, until: int.min(lease.until, until))
  fn() { exchange.allowed(context, bot, call, lease, speaker) }
}

fn live(room: Room, speaker: Speaker) -> Bool {
  exchange.identify(room.bot, room.roster, speaker.track) == Ok(speaker)
}

fn keep(room: Room, key: String, job: Job) -> Room {
  Room(..room, jobs: dict.insert(room.jobs, key, job))
}

fn drop(room: Room, key: String) -> Room {
  Room(..room, jobs: dict.delete(room.jobs, key))
}

fn cancel(room: Room, job: Job) -> Nil {
  case job.stage {
    Waiting(receipt) -> exchange.cancel(room.context, receipt)
    Recording | Synthesizing -> Nil
  }
}

fn finish(room: Room) -> Nil {
  ffi_worker.close(room.lease.gate)
  transport.leave(room.link)
  list.each(dict.values(room.jobs), cancel(room, _))
}
