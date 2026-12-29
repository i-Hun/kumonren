select id from wiki.page where id = $1 and scope = $2 and not deleted
  and title <> '' and agent = '' and kind = 'project' for update;
