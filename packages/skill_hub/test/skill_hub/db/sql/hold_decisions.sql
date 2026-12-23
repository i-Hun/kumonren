-- A test lets every decision wait. Reads and row locks go on.
lock table skill_hub.proposal in share mode;
