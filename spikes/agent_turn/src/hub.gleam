import gleam/option.{type Option}

pub type Member {
  Member(project: String)
}

pub type Question {
  Question(project: String, topic: String)
}

pub type Answer {
  Answer(String)
}

pub type Failure {
  Forbidden
  Missing
}

pub type MemoryPort =
  fn(String, String) -> Option(String)

pub opaque type Turn {
  Turn(topic: String, recall: fn() -> Option(String))
}

pub fn recall(turn: Turn) -> #(String, Option(String)) {
  #(turn.topic, turn.recall())
}

pub type Engine =
  fn(Turn) -> Result(Answer, Failure)

pub fn ask(
  member: Member,
  question: Question,
  memory: MemoryPort,
  engine: Engine,
) -> Result(Answer, Failure) {
  case member.project == question.project {
    False -> Error(Forbidden)
    True ->
      engine(
        Turn(question.topic, fn() { memory(member.project, question.topic) }),
      )
  }
}
