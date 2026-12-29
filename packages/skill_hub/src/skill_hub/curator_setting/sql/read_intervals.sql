select owner, every_hours
from skill_hub.curator_setting
where owner = any($1::text[]) and every_hours is not null;
