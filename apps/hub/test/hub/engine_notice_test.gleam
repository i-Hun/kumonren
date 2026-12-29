import agent_loop
import history

pub fn the_cut_reply_notice_is_the_one_the_planner_knows_test() -> Nil {
  assert agent_loop.cut_reply_text == history.cut_reply_notice
}
