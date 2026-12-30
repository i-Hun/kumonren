//// The caller's vault and failures returned by the settings store.

/// The vault. `seal` and `open` get the name of the setting, to which a sealed
/// value is bound.
/// The vault refused. Why is not told: it could hold the value.
pub type SealFailure {
  Unsealable
}

pub type Seals {
  Seals(
    seal: fn(String, String) -> Result(String, SealFailure),
    open: fn(String, String) -> Result(String, SealFailure),
  )
}

pub type StoreError {
  Unavailable
  Changed
  Broken(detail: String)
}
