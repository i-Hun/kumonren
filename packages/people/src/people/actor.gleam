//// Who lets a person in or shuts them out, between the action log and the
//// rules, which know nothing of the log.

import audit
import people/domain

pub fn from_audit(actor: audit.Actor) -> domain.Actor {
  case actor {
    audit.Person(id:) -> domain.Someone(id:)
    audit.Installation -> domain.Installation
    audit.Engine -> domain.Engine
    audit.Anonymous -> domain.Anonymous
  }
}

pub fn to_audit(actor: domain.Actor) -> audit.Actor {
  case actor {
    domain.Someone(id:) -> audit.Person(id:)
    domain.Installation -> audit.Installation
    domain.Engine -> audit.Engine
    domain.Anonymous -> audit.Anonymous
  }
}
