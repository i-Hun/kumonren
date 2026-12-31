delete from skill_hub.withheld_key
where key = $1 and scope = $2 and name = $3 returning key;
