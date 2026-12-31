delete from directory.settings where revision = $1 returning revision;
