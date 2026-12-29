import model_probe
import models/domain
import models/ports

fn answering(output: String) -> ports.Provider {
  ports.Provider(send: fn(_) {
    Ok(domain.Answer("m", output, 1, 1, domain.no_cache))
  })
}

fn failing(failure: domain.Failure) -> ports.Provider {
  ports.Provider(send: fn(_) { Error(ports.Interrupted(failure)) })
}

pub fn a_text_answer_passes_test() -> Nil {
  let provider = answering("{\"content\":\"OK\",\"reasoning\":\"\"}")
  assert model_probe.ask(provider, "m", max_output_tokens: 8000) == Ok(Nil)
}

pub fn an_empty_answer_fails_test() -> Nil {
  let provider = answering("{\"content\":\"\",\"reasoning\":\"\"}")
  assert model_probe.ask(provider, "m", max_output_tokens: 8000)
    == Error(model_probe.BadAnswer("the answer is empty"))
}

pub fn failures_have_plain_categories_test() -> Nil {
  let ask = fn(failure) {
    model_probe.ask(failing(failure), "m", max_output_tokens: 8)
  }
  assert ask(domain.NotConnected) == Error(model_probe.Unreachable)
  assert ask(domain.Refused(401, domain.NotAsked))
    == Error(model_probe.Unauthorized)
  assert ask(domain.Refused(404, domain.NotAsked))
    == Error(model_probe.ModelNotFound)
  assert ask(domain.Lost("timeout")) == Error(model_probe.TimedOut)
}
