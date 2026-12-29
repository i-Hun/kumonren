//// How an agent reaches its person outside the running answer.

import agent_loop.{type TurnTool}
import gleam/json.{type Json}

/// The hub tool `chat_message`.
pub fn chat_message(name: String) -> TurnTool {
  agent_loop.recorded_tool(
    name,
    "Write first to the chat account that your person linked, when they should hear of something without having asked in that chat. Their settings may have them allow the text first. A reply there starts in the chat's own conversation, which does not see this one, so write the message to stand alone.",
    object(
      [
        #(
          "text",
          property("string", [
            description("The message, short enough for one chat message."),
          ]),
        ),
      ],
      "text",
    ),
  )
}

/// The only tool of a turn in a shared thread.
pub fn create_card(name: String) -> TurnTool {
  let properties = [
    #("title", property("string", [description("What has to be done.")])),
    #(
      "description",
      property("string", [description("What is needed to understand it.")]),
    ),
  ]
  agent_loop.recorded_tool(
    name,
    "Create one card on the board of the team of this chat channel. It is not assigned and not started. The same title and description again make no second card.",
    object(properties, "title"),
  )
}

/// The arguments of the hub tool `wake`.
pub fn wake() -> Json {
  object(
    [
      #("process", property("integer", [#("minimum", json.int(1))])),
      #(
        "line",
        property("string", [description("Literal text to find in the output.")]),
      ),
    ],
    "process",
  )
}

fn description(text: String) -> #(String, Json) {
  #("description", json.string(text))
}

fn property(kind: String, about: List(#(String, Json))) -> Json {
  json.object([#("type", json.string(kind)), ..about])
}

fn object(properties: List(#(String, Json)), required: String) -> Json {
  json.object([
    #("type", json.string("object")),
    #("properties", json.object(properties)),
    #("required", json.array([required], json.string)),
    #("additionalProperties", json.bool(False)),
  ])
}
