# AskUserForm multiselect with `tree`: two-level groups of choices.

test_that("a tree is validated and its leaves are the choices", {
  tree <- list(`14.1 Disposition` = list(Disposition = c("t_ds", "t_ds_eot")),
               `14.3 Safety` = list(`AE summary` = "t_ae_sum", `AE by SOC` = c("t_ae_socpt", "t_ae_pt")),
               Other = c("l_x"))
  spec <- .form_validate_fields(list(list(name = "tfls", label = "TFLs", type = "multiselect", tree = tree)))
  expect_false(is.character(spec))
  expect_identical(spec[[1]]$choices, c("t_ds", "t_ds_eot", "t_ae_sum", "t_ae_socpt", "t_ae_pt", "l_x"))
  expect_identical(spec[[1]]$tree[[2]]$groups[[2]]$items, c("t_ae_socpt", "t_ae_pt"))
  expect_true(is.na(spec[[1]]$tree[[3]]$groups[[1]]$label))
  expect_match(.form_validate_fields(list(list(name = "x", type = "select", tree = tree))), "for type \"multiselect\"")
  expect_match(.form_validate_fields(list(list(name = "x", type = "multiselect", choices = "t_ds", tree = tree))),
               "must be in `choices`")
  expect_match(.form_validate_fields(list(list(name = "x", type = "multiselect", tree = list("a", "b")))), "named list")
  mixed <- .form_tree(list(S = stats::setNames(list(c("a", "b"), c("c", "d")), c("", "fam"))))
  expect_true(is.na(mixed[[1]]$groups[[1]]$label))
  expect_identical(mixed[[1]]$groups[[2]]$label, "fam")
})

test_that("the tree UI has a search box, check-all boxes per group, the defaults checked", {
  tree <- .form_tree(list(A = list(a1 = c("x", "y")), B = "z"))
  html <- as.character(.tree_select_ui("ca_form_f1", "TFLs", tree, value = "y"))
  expect_match(html, 'class="ca-tree mb-2" data-input="ca_form_f1"', fixed = TRUE)
  expect_match(html, "ca-tree-search", fixed = TRUE)
  expect_identical(lengths(regmatches(html, gregexpr("ca-tree-all", html))), 3L)   # A, a1, B
  expect_match(html, '<input type="checkbox" value="y" checked/>', fixed = TRUE)
  expect_match(html, 'ca-tree-grp ca-tree-l1 is-open', fixed = TRUE)                # the group of a default is open
  field <- .form_validate_fields(list(list(name = "t", label = "TFLs", type = "multiselect",
                                           tree = list(A = c("x", "y")), default = "x")))[[1]]
  expect_match(as.character(.form_field_input(field, 1L)), "ca-tree", fixed = TRUE)
  expect_identical(.form_collect(list(field), list(t = list("x", "y")))$values$t, c("x", "y"))
})
