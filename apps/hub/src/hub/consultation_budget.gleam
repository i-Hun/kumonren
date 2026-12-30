//// Only advisor mode leaves a continuation allowance across spending limits.

import hub/consultation.{type Mode, Advisor, Specialist}
import hub/context.{type Context}
import hub/model_meter
import identity
import model_routes
import models

pub fn admission(
  lead: Context,
  selected: Context,
  parent: identity.Grant,
  mode: Mode,
) -> #(models.Meter, Int, Int) {
  case mode {
    Specialist -> #(selected.meter(parent, selected.answer_route), 0, 0)
    Advisor -> {
      let headroom =
        model_routes.maximum_admissible_micro(
          lead.answer_route,
          lead.input_tokens,
        )
      let meter =
        model_meter.claimed_with_headroom(
          selected.database,
          parent,
          selected.answer_route,
          headroom,
        )
      #(meter, headroom, 1)
    }
  }
}
