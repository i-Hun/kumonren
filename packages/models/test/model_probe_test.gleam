import gleam/erlang/process
import model_probe
import models/domain
import models/input
import models/ports

fn answering(output: String) -> ports.Provider {
  ports.Provider(send: fn(_) {
    Ok(domain.Answer("m", output, 1, 1, domain.no_cache))
  })
}

fn failing(failure: domain.Failure) -> ports.Provider {
  ports.Provider(send: fn(_) { Error(ports.Interrupted(failure)) })
}

pub fn a_call_passes_and_a_text_does_not_test() -> Nil {
  let ask = fn(output) {
    model_probe.ask(answering(output), "m", max_output_tokens: 8000)
  }
  let call = "{\"id\":\"1\",\"name\":\"ready\",\"arguments\":\"{}\"}"
  let bad = fn(detail) { Error(model_probe.BadAnswer(detail)) }
  assert ask("{\"content\":\"\",\"tool_calls\":[" <> call <> "]}") == Ok(Nil)
  assert ask("{\"content\":\"\",\"tool_calls\":[],\"cut\":true}") == Ok(Nil)
  assert ask("{\"content\":\"OK\",\"tool_calls\":[]}")
    == bad("the model answered but did not use the tool it was given")
  assert ask("{\"content\":\"\",\"tool_calls\":[]}")
    == bad("the answer is empty")
  assert ask("{\"content\":\"\",\"tool_calls\":[],\"declined\":true}")
    == bad("the provider declined to answer")
}

pub fn the_question_brings_one_tool_test() -> Nil {
  let asked = process.new_subject()
  let provider =
    ports.Provider(send: fn(request) {
      process.send(asked, input.content(request.input).tools)
      Error(ports.Interrupted(domain.NotConnected))
    })
  let _ = model_probe.ask(provider, "m", max_output_tokens: 8000)
  let assert Ok([tool]) = process.receive(asked, within: 0)
  assert tool.name == "ready"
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
