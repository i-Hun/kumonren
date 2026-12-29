-- Keep the current archive state stable through publication or activation.
lock table skill_hub.archive in share mode nowait;
