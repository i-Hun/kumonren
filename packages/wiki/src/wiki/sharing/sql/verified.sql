select source, text, topic
from wiki.statement
where page_id = $1 and number = $2 and whole_source;
