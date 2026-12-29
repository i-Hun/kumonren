//// The servers that make and watch videos. `hub/config` reads the environment
//// and calls this with its reader.

import gleam/option.{type Option}
import hub/company.{type Problem}
import hub/media_setting
import model_media

/// For a whole video. The engine waits 630 seconds for an answer of the hub.
pub const generation_ms = 540_000

/// Since the send, when a video that is still no file will not become one: the
/// time to make it and half a minute to keep it. A repeated call waits as long,
/// so this too is less than the engine waits.
pub const kept_ms = 570_000

pub const analysis_ms = 300_000

const poll_ms = 5000

/// Nothing set means that no agent makes videos.
pub fn generation(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
) -> Result(Option(model_media.Drawer), Problem) {
  use server <- media_setting.read(
    get,
    other_secrets,
    "KUMONREN_VIDEO_GENERATION",
  )
  model_media.openai_filmer(
    url: server.url,
    key: server.key,
    model: server.model,
    price_version: server.price_version,
    video_price: server.price,
    timeout_ms: generation_ms,
    poll_ms:,
  )
}

/// Nothing set means that no agent watches videos.
pub fn analysis(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
) -> Result(Option(model_media.Watcher), Problem) {
  use server <- media_setting.read(
    get,
    other_secrets,
    "KUMONREN_VIDEO_ANALYSIS",
  )
  model_media.openai_watcher(
    url: server.url,
    key: server.key,
    model: server.model,
    price_version: server.price_version,
    video_price: server.price,
    timeout_ms: analysis_ms,
  )
}
