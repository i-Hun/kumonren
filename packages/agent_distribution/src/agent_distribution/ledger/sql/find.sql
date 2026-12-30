select name, source, commit_id, reviewed, approval, revision, entries
from agent_distribution.installation where owner = $1;
