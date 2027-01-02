select name, kind, address, region, project, sign_in, role, sealed_key, models,
  revision
from models.provider order by addition_order;
