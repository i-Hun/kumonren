import gleam/dict
import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import models
import models/domain
import models/input
import models/ports

fn send(provider: models.Provider) -> Result(domain.Answer, ports.Interrupted) {
  send_with(provider, None)
}

fn send_with(
  provider: models.Provider,
  show: Option(fn(String) -> Result(Nil, models.NotShown)),
) -> Result(domain.Answer, ports.Interrupted) {
  let assert Ok(input) = input.parse("{\"messages\":[]}")
  provider.send(ports.Request(
    request_id: "question",
    route: "model-a",
    input:,
    images: dict.new(),
    max_output_tokens: 100,
    show:,
    cache_hints: False,
  ))
}

pub fn guarded_provider_checks_before_each_send_test() -> Nil {
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.request_id)
      Ok(models.Answer(request.route, "answer", 5, 7, 0, 0))
    })
  let stop = process.new_subject()
  let allowed = fn() { process.receive(stop, within: 0) == Error(Nil) }
  let provider = models.guarded_provider(provider, allowed)
  let assert Ok(answer) = send(provider)
  assert answer.output == "answer"
  assert process.receive(sent, within: 0) == Ok("question")
  process.send(stop, Nil)
  assert send(provider) == Error(ports.Interrupted(domain.Lost("cancelled")))
  assert process.receive(sent, within: 0) == Error(Nil)
}

type Pending {
  Pending(
    owner: process.Pid,
    worker: process.Pid,
    stop: process.Subject(Nil),
    reply: process.Subject(Result(domain.Answer, ports.Interrupted)),
  )
}

fn pending() -> Pending {
  let started = process.new_subject()
  let reply = process.new_subject()
  let owner =
    process.spawn_unlinked(fn() {
      let stop = process.new_subject()
      let allowed = fn() { process.receive(stop, within: 0) == Error(Nil) }
      let provider =
        models.provider(fn(request) {
          process.send(started, #(process.self(), stop))
          process.sleep(3000)
          Ok(models.Answer(request.route, "too late", 5, 7, 0, 0))
        })
        |> models.guarded_provider(allowed)
      process.send(reply, send(provider))
    })
  let assert Ok(#(worker, stop)) = process.receive(started, within: 2000)
  Pending(owner:, worker:, stop:, reply:)
}

pub fn guarded_provider_reaps_a_cancelled_send_test() -> Nil {
  let call = pending()
  process.send(call.stop, Nil)
  assert process.receive(call.reply, within: 1000)
    == Ok(Error(ports.Interrupted(domain.Lost("cancelled"))))
  assert !process.is_alive(call.worker)
}

pub fn guarded_provider_survives_a_crash_during_the_send_test() -> Nil {
  let call = pending()
  process.kill(call.worker)
  assert process.receive(call.reply, within: 1000)
    == Ok(Error(ports.Interrupted(domain.Lost("connection"))))
}

pub fn guarded_provider_stops_when_its_caller_dies_test() -> Nil {
  let call = pending()
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(call.worker), fn(_) {
      Nil
    })
  process.kill(call.owner)
  assert process.selector_receive(down, within: 1000) == Ok(Nil)
}

pub fn guarded_provider_refuses_streams_before_sending_test() -> Nil {
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.request_id)
      Ok(models.Answer(request.route, "answer", 5, 7, 0, 0))
    })
    |> models.guarded_provider(fn() { True })
  assert send_with(provider, Some(fn(_) { Ok(Nil) }))
    == Error(ports.Interrupted(domain.Unusable("streaming_not_supported")))
  assert process.receive(sent, within: 0) == Error(Nil)
}
