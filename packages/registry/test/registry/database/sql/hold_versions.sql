-- A test lets every write of a version wait. Reads go on.
lock table registry.resource_version in share mode;
