insert into models.refused_send (request_id) values ($1)
on conflict do nothing;
