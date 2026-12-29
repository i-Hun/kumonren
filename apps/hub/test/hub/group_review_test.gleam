import hub/group_review

pub fn the_plan_policy_covers_all_steps_but_only_the_asking_subset_nominates_test() -> Nil {
  let rows = [#(1, "server/read"), #(2, "server/change")]
  let text = "display text is not a tool selection"
  let receipt = group_review.receipt("routes", True, rows, [2], text)
  assert group_review.coverage(receipt, text)
    == Ok(group_review.Coverage(
      asking: ["server/change"],
      covered: [
        "server/read",
        "server/change",
      ],
      together: True,
    ))
}

pub fn an_independent_list_only_covers_its_approval_subset_test() -> Nil {
  let rows = [#(1, "server/read"), #(2, "server/change")]
  let receipt =
    group_review.receipt("routes", False, rows, [2], "exact question")
  assert group_review.coverage(receipt, "exact question")
    == Ok(group_review.Coverage(
      asking: ["server/change"],
      covered: [
        "server/change",
      ],
      together: True,
    ))
  assert group_review.member(receipt, 2, "server/change")
  assert !group_review.member(receipt, 1, "server/read")
}

pub fn a_different_card_cannot_use_the_list_binding_test() -> Nil {
  let receipt =
    group_review.receipt(
      "routes",
      False,
      [#(1, "server/find")],
      [1],
      "exact question",
    )
  assert group_review.coverage(receipt, "modified question")
    == Error(group_review.ProofMissing)
  assert group_review.confirmation("1\nroutes") == Ok(#("1", "routes"))
  assert group_review.coverage("1\nroutes", "exact question")
    == Error(group_review.ProofMissing)
}
