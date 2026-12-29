//// Turns the names of an operation into what the sandbox is asked for. Only
//// the operator says what a name stands for, and there is no other one to fall
//// back on.

import gleam/option.{type Option}
import gleam/result
import offers
import sandbox

pub fn resolve(
  offered: offers.Catalog,
  image image: Option(String),
  size size: Option(String),
) -> Result(sandbox.Asked, sandbox.Refusal) {
  use found <- result.map(
    offers.resolve(offered, offers.Choice(image:, size:))
    |> result.map_error(refusal),
  )
  sandbox.asked(
    image: option.map(found.image, fn(image) { #(image.name, image.reference) }),
    size: option.map(found.size, fn(size) {
      #(size.name, size.cpus, size.memory_mb)
    }),
  )
}

fn refusal(unknown: offers.Unknown) -> sandbox.Refusal {
  case unknown {
    offers.UnknownImage -> sandbox.UnknownImage
    offers.UnknownSize -> sandbox.UnknownSize
  }
}
