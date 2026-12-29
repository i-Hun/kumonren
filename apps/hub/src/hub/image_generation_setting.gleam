//// The server that makes images. `hub/config` reads the environment and calls
//// this with its reader.

import gleam/option.{type Option}
import hub/company.{type Problem}
import hub/media_setting
import model_media

/// An image may take a server a few minutes.
pub const timeout_ms = 300_000

/// Nothing set means that no agent makes images.
pub fn read(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
) -> Result(Option(model_media.Drawer), Problem) {
  use server <- media_setting.read(
    get,
    other_secrets,
    "KUMONREN_IMAGE_GENERATION",
  )
  model_media.openai_drawer(
    url: server.url,
    key: server.key,
    model: server.model,
    price_version: server.price_version,
    image_price: server.price,
    timeout_ms:,
  )
}
