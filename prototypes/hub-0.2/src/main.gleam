import engine
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import hub
import identity
import inspect
import route
import types

pub fn main() {
  case env("I2_MODE", "") {
    "reset" -> reset_mode()
    "trial" -> trial_mode()
    _ -> usage()
  }
}

fn usage() -> Nil {
  io.println("usage: I2_MODE=reset|trial")
  inspect.exit_code(1)
}

fn reset_mode() -> Nil {
  case inspect.reset() {
    Ok(Nil) -> {
      io.println("reset ok")
      inspect.exit_code(0)
    }
    Error(reason) -> {
      io.println(reason)
      inspect.exit_code(1)
    }
  }
}

fn trial_mode() -> Nil {
  let trial_id = env("I2_TRIAL_ID", "t-1")
  let out_path = env("I2_OUT", "/out/trial.json")
  let pair_dir = env("I2_PAIR_DIR", "/pair")
  case hub.start(pair_dir) {
    Error(_) -> {
      io.println("pair_invalid")
      inspect.exit_code(1)
    }
    Ok(h) -> {
      case identity.session_mint("owner", "atlas-comparer", 900) {
        Error(_) -> {
          let _ = hub.stop(h)
          inspect.exit_code(1)
        }
        Ok(token) -> {
          let result = engine.run(h, token, trial_id)
          let _ = hub.stop(h)
          case write_record(out_path, trial_id) {
            Error(_) -> {
              io.println(trial_id <> " state=write_failed")
              inspect.exit_code(1)
            }
            Ok(Nil) ->
              case result {
                Ok(engine.Completed(report)) -> {
                  let audit_count = list.length(inspect.audit_rows(trial_id))
                  let citations_count = route.citations_count(report.deltas)
                  let reconcile_ok = inspect.reconcile() == []
                  io.println(
                    trial_id
                    <> " state=done duration_ms="
                    <> int.to_string(report.duration_ms)
                    <> " deltas="
                    <> int.to_string(list.length(report.deltas))
                    <> " citations="
                    <> int.to_string(citations_count)
                    <> " aggregates=1 cost_micro="
                    <> int.to_string(report.cost_micro)
                    <> " audit="
                    <> int.to_string(audit_count)
                    <> " reconcile_ok="
                    <> bool_text(reconcile_ok),
                  )
                  inspect.exit_code(0)
                }
                Ok(engine.Cancelled) -> {
                  io.println(trial_id <> " state=cancelled")
                  inspect.exit_code(0)
                }
                Ok(engine.Interrupted(reason)) -> {
                  io.println(trial_id <> " state=interrupted reason=" <> reason)
                  inspect.exit_code(0)
                }
                Error(_) -> {
                  io.println(trial_id <> " state=failed")
                  inspect.exit_code(1)
                }
              }
          }
        }
      }
    }
  }
}

fn write_record(
  out_path: String,
  trial_id: String,
) -> Result(Nil, types.Failure) {
  let record = inspect.record_json(trial_id)
  case record == "{}" {
    True -> Ok(Nil)
    False -> inspect.write_file(out_path, record)
  }
}

fn env(key: String, default: String) -> String {
  result.unwrap(inspect.env(key), default)
}

fn bool_text(value: Bool) -> String {
  case value {
    True -> "true"
    False -> "false"
  }
}
