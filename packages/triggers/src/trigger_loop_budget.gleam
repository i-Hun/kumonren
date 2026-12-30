//// Spend admission for the exact loop openings in a reservation transaction.

import triggers/loop_budget/postgres

pub type Budget =
  postgres.Budget

pub const lock = postgres.lock

pub const block = postgres.block
