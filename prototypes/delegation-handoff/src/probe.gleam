import runtime

pub type Counts {
  Counts(
    calls: Int,
    cards: Int,
    runs: Int,
    reservations: Int,
    queue: Int,
    results: Int,
    inbox: Int,
    charges: Int,
    steps: Int,
    active_slots: Int,
  )
}

pub type Claim {
  Admitted(run_id: String)
  Denied(reason: String)
}

pub type Race {
  Race(first: Claim, second: Claim, blocked: Bool)
}

pub type WorkerResult {
  WorkerResult(mode: String, code: Int, output: String)
}

pub type AskRace {
  AskRace(
    blocked: Bool,
    first: Result(runtime.Answer, runtime.Failure),
    second: Result(runtime.Answer, runtime.Failure),
  )
}

pub type SideCounts {
  SideCounts(
    calls: Int,
    cards: Int,
    runs: Int,
    reservations: Int,
    queue: Int,
    results: Int,
    inbox: Int,
    charges: Int,
    active_slots: Int,
  )
}

pub type AdmissionState {
  AdmissionState(
    call: String,
    run: String,
    reservation: String,
    queue: String,
    card: String,
    active_call_id: String,
  )
}

@external(erlang, "db_ffi", "simultaneous_asks")
pub fn ask_race(
  caller: runtime.Agent,
  caller_session: runtime.Session,
  target: runtime.Agent,
  target_session: runtime.Session,
  first_question: String,
  first_key: String,
  second_question: String,
  second_key: String,
) -> AskRace

@external(erlang, "db_ffi", "with_locked_execution")
pub fn while_executing(
  caller: runtime.Agent,
  caller_session: runtime.Session,
  target: runtime.Agent,
  target_session: runtime.Session,
  question: String,
  key: String,
  probe: fn() -> a,
) -> #(Result(runtime.Answer, runtime.Failure), Result(a, String))

@external(erlang, "db_ffi", "side_counts")
pub fn side_counts() -> SideCounts

@external(erlang, "db_ffi", "admission_state")
pub fn admission_state(call_id: String) -> AdmissionState

@external(erlang, "process_ffi", "monotonic_ms")
pub fn now_ms() -> Int

@external(erlang, "db_ffi", "reset")
pub fn reset() -> Nil

@external(erlang, "db_ffi", "counts")
pub fn counts() -> Counts

@external(erlang, "db_ffi", "session_count")
pub fn session_count() -> Int

@external(erlang, "db_ffi", "secret_length")
pub fn secret_length() -> Int

@external(erlang, "db_ffi", "race_claims")
pub fn claim_race(
  first_call: String,
  first_question: String,
  second_call: String,
  second_question: String,
  mode: String,
) -> Race

@external(erlang, "db_ffi", "claim_once")
pub fn claim_once(call_id: String, question: String) -> Claim

@external(erlang, "db_ffi", "complete_claim")
pub fn complete_claim(run_id: String) -> Nil

@external(erlang, "db_ffi", "create_card")
pub fn create_card(
  card_id: String,
  call_key: String,
  question: String,
  reviewer: String,
  blockers: List(String),
) -> Nil

@external(erlang, "db_ffi", "set_card_done")
pub fn set_card_done(card_id: String) -> Nil

@external(erlang, "process_ffi", "put_env")
pub fn put_env(name: String, value: String) -> Nil

@external(erlang, "process_ffi", "run_worker")
pub fn run_worker(mode: String) -> WorkerResult

pub type Paused {
  Paused(point: String, os_pid: String)
}

pub type WorkerHandle

pub type DeliveryState {
  DeliveryState(ack: Bool, delivered: Bool)
}

@external(erlang, "process_ffi", "start_worker")
pub fn start_worker(mode: String, point: String) -> WorkerHandle

@external(erlang, "process_ffi", "wait_paused")
pub fn wait_paused(
  handle: WorkerHandle,
  timeout_ms: Int,
) -> Result(Paused, String)

@external(erlang, "process_ffi", "kill9")
pub fn kill9(handle: WorkerHandle, os_pid: String) -> Nil

@external(erlang, "process_ffi", "release")
pub fn release(handle: WorkerHandle) -> Nil

@external(erlang, "process_ffi", "await_worker")
pub fn await_worker(handle: WorkerHandle) -> WorkerResult

@external(erlang, "db_ffi", "delivery_state")
pub fn delivery_state(call_id: String) -> DeliveryState

@external(erlang, "db_ffi", "recover_orphans")
fn recover_orphans() -> List(String)

/// A new worker process starts: runtime.start() runs orphan recovery before
/// serving; the parent VM may still hold an older runtime, so call the same
/// recovery step directly in the database.
pub fn resume_after_restart() -> Nil {
  let _ = recover_orphans()
  Nil
}
