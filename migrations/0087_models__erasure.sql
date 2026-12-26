-- Owner: packages/models. Applied migrations are never edited; add a new file.
-- A saved answer is still never changed. Erasure deletes it (ADR-0103).

drop trigger answer_is_append_only on models.answer;

create trigger answer_is_append_only
before update or truncate on models.answer
for each statement execute function models.refuse_change();
