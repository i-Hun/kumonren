select digest, response from delegation.command where lead_turn_id = $1 and command_key = $2;
