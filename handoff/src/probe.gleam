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
