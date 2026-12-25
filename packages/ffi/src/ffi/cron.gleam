//// The bridge to the cron expressions of Oban.

/// The first time after `seconds` that matches the expression. Both are seconds
/// since 1970 of the same clock, whatever zone that clock is of. An `Error` is
/// an expression that Oban does not take.
@external(erlang, "Elixir.Ffi.Cron", "next_after")
pub fn next_after(expression: String, seconds: Int) -> Result(Int, Nil)
