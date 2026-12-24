//// What stops the start of the workers. No database needed.

import gleam/otp/actor
import gleam/string
import jobs

fn refusal(url: String, workers: List(jobs.Worker)) -> String {
  let assert Error(actor.InitFailed(text)) =
    jobs.supervised(url, workers).start()
  text
}

fn worker(lease_seconds: Int, idle_ms: Int) -> jobs.Worker {
  jobs.worker(queue: "mail", lease_seconds:, idle_ms:, run: fn(_) { jobs.done })
}

const url = "postgres://user:open-sesame@127.0.0.1:1/nowhere"

pub fn wrong_settings_stop_the_start_with_a_clear_text_test() -> Nil {
  assert refusal(url, []) == "there is no worker to start"
  assert refusal(url, [worker(2, 1), worker(3, 1)])
    == "two workers of the queue mail"
  assert refusal(url, [worker(1, 1)])
    == "the worker of the queue mail needs a lease of at least 2 seconds"
  assert refusal(url, [worker(2, 0)])
    == "the worker of the queue mail needs a pause of at least 1 ms"
}

pub fn password_of_a_wrong_url_is_not_told_test() -> Nil {
  let text = refusal("postgres://user:open-sesame@host", [worker(2, 1)])
  assert text == "the URL of the database is not valid"
  assert !string.contains(text, "open-sesame")
}
