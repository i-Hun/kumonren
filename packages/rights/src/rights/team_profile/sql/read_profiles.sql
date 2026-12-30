select scope, name, mark
from rights.team_profile
where scope = any($1::text[]);
