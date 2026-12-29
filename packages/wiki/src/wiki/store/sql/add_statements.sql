insert into wiki.statement (page_id, number, position, text, source, by_person, topic, whole_source)
select $1, $2, position, text, source, by_person, topic,
       not given.by_person and given.topic <> '' and (
         exists (select 1 from wiki.page p join wiki.evidence e on e.scope = p.scope
                 where p.id = $1 and e.source = given.source and e.body = given.text and e.body <> '')
         or exists (select 1 from wiki.statement prior
                    where prior.page_id = $1 and prior.number = $2 - 1 and prior.whole_source
                      and prior.source = given.source and prior.text = given.text and prior.topic = given.topic)
       )
from unnest($3::text[], $4::text[], $5::boolean[], $6::text[])
  with ordinality as given (text, source, by_person, topic, position);
