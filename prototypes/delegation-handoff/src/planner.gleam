import gleam/int
import gleam/list
import gleam/string

pub type Op {
  Extract
  Sum
  Render
}

pub type Error {
  NoNumbers
  InvalidNumber
}

pub fn plan(_question: String) -> List(Op) {
  [Extract, Sum, Render]
}

pub fn valid_question(input: String) -> Bool {
  has_digits(input)
  && !string.contains(input, "\\")
  && !string.contains(input, "\n")
  && !string.contains(input, "\t")
}

pub fn has_digits(input: String) -> Bool {
  list.any(string.to_graphemes(input), fn(char) {
    case int.parse(char) {
      Ok(_) -> True
      Error(_) -> False
    }
  })
}

pub fn execute(op: Op, input: String) -> Result(String, Error) {
  case op {
    Extract -> extract_numbers(input)
    Sum -> sum_numbers(input)
    Render -> render_number(input)
  }
}

fn extract_numbers(input: String) -> Result(String, Error) {
  let #(runs, current) =
    list.fold(string.to_graphemes(input), #([], ""), fn(state, char) {
      let #(runs, current) = state
      case int.parse(char) {
        Ok(_) -> #(runs, current <> char)
        Error(_) ->
          case current {
            "" -> #(runs, "")
            _ -> #(list.append(runs, [current]), "")
          }
      }
    })
  let runs = case current {
    "" -> runs
    _ -> list.append(runs, [current])
  }
  case runs {
    [] -> Error(NoNumbers)
    _ -> Ok(string.join(runs, ","))
  }
}

fn sum_numbers(input: String) -> Result(String, Error) {
  let numbers = string.split(input, ",")
  case list.try_map(numbers, int.parse) {
    Ok(values) -> Ok(int.to_string(list.fold(values, 0, int.add)))
    Error(_) -> Error(InvalidNumber)
  }
}

fn render_number(input: String) -> Result(String, Error) {
  case int.parse(input) {
    Ok(value) -> Ok(int.to_string(value))
    Error(_) -> Error(InvalidNumber)
  }
}
