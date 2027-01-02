insert into autonomy.unasked_team (team) values ($1) on conflict (team) do nothing;
