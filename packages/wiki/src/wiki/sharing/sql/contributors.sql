select distinct (team || '') as team, (owner_scope || '') as owner_scope from wiki.live_contribution
where team = any($1::text[]) and ($2::text = '' or project_id = $2);
