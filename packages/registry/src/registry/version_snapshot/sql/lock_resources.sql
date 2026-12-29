-- Normal registry writes (including label moves) lock the resource row first.
lock table registry.resource in exclusive mode nowait;
