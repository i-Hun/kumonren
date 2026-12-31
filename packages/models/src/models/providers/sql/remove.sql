delete from models.provider where name = $1 returning name;
