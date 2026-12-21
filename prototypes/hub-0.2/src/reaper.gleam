import db
import engine
import gleam/list
import identity

/// Sweeper: turns from an older hub epoch and turns whose Engine is dead
/// become lost. Each lost turn is an interrupted trial; open reservations are
/// settled at the full hold.
pub fn sweep() -> List(String) {
  let epoch = db.epoch()
  let stale = db.stale_trials(epoch)
  let lost_stale =
    list.filter_map(stale, fn(trial_id) {
      case db.lose_trial(identity.new_id("ev"), trial_id, "stale_epoch") {
        Ok(_) -> Ok(trial_id)
        Error(_) -> Error(Nil)
      }
    })
  let dead =
    db.running_trials()
    |> list.filter(fn(trial_id) {
      engine.owner_registered(trial_id) && !engine.owner_alive(trial_id)
    })
  let lost_dead =
    list.filter_map(dead, fn(trial_id) {
      case db.lose_trial(identity.new_id("ev"), trial_id, "engine_lost") {
        Ok(_) -> Ok(trial_id)
        Error(_) -> Error(Nil)
      }
    })
  list.append(lost_stale, lost_dead)
}
