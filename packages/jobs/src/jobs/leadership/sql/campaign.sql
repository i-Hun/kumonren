-- Zero means that another direct session owns the lock.
select jobs.campaign() as epoch;
