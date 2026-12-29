-- Every disk of a board, whose rows go with them: the person is erased.
delete from tasks.card_disk where board_id = $1 returning name;
