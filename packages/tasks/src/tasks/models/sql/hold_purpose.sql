-- Hold the positive choice against replacement or clearing until commit.
select model from tasks.purpose_model
where board_id = $1 and purpose = $2
for share nowait;
