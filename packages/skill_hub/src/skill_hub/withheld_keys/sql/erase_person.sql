delete from skill_hub.withheld_key
where scope = 'personal/' || $1::text or (scope = 'personal' and name = $1);
