//// How much the personal agent guides its model. The setting of the hub,
//// named in its claim reply; it changes no right.

import gleam/dynamic/decode.{type Decoder}

pub type ModelProfile {
  /// Strong models: few tools; the model manages its context itself.
  Free
  /// Weaker or local models: more tools and earlier summaries.
  Guided
}

pub fn decoder() -> Decoder(ModelProfile) {
  use name <- decode.then(decode.string)
  case name {
    "free" -> decode.success(Free)
    "guided" -> decode.success(Guided)
    _ -> decode.failure(Free, "a model profile")
  }
}
