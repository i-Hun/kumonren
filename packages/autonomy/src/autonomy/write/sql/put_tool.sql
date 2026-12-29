insert into autonomy.tool_rule (person, tool, value)
values ($1, $2, $3)
on conflict (person, tool) do update set value = excluded.value;
