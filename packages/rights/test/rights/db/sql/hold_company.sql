-- Holds the lock that every change of a role takes, so that others wait.
select scope
from rights.scope
where scope = 'company'
for update;
