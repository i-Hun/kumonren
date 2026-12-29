-- Also exclude writes directly to the versions table without blocking reads.
lock table registry.resource_version in share row exclusive mode nowait;
