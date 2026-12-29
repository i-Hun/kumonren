-- Keep grants and the set of checked agent digests stable until commit.
lock table skill_hub.access, skill_hub.card in share row exclusive mode nowait;
