# A grouping field's presets: ready-made splits shown as buttons above the rows.

test_that("presets are validated, kept named, and only for grouping fields", {
  f <- list(name = "groups", label = "Groups", type = "grouping", choices = c("a", "b", "a + x"),
            default = "Mono: a, b; Combo: a + x",
            presets = list(`Mono vs Combo` = "Mono: a, b; Combo: a + x", `Low / high` = "Low: a; High: b"))
  spec <- .form_validate_fields(list(f))
  expect_false(is.character(spec))
  expect_identical(names(spec[[1]]$presets), c("Mono vs Combo", "Low / high"))
  expect_match(.form_validate_fields(list(modifyList(f, list(type = "multiselect")))), "for type \"grouping\"")
  g <- f; g$presets <- list("x"); expect_match(.form_validate_fields(list(g)), "must be named")
  h <- f; h$presets <- NULL; expect_null(.form_validate_fields(list(h))[[1]]$presets)
})

test_that("each preset is a button carrying its rows; the default's button is active", {
  spec <- .form_validate_fields(list(list(name = "groups", label = "Groups", type = "grouping", choices = c("a", "b", "a + x"),
    default = "Mono: a, b; Combo: a + x", presets = list(`Mono vs Combo` = "Mono: a, b; Combo: a + x", `Low / high` = "Low: a; High: b"))))
  html <- as.character(.form_field_input(spec[[1]], 1L))
  expect_match(html, "Start from:", fixed = TRUE)
  expect_match(html, 'class="btn btn-sm btn-outline-primary ca-grp-preset active"', fixed = TRUE)
  expect_match(html, '[{&quot;name&quot;:&quot;Low&quot;,&quot;items&quot;:[&quot;a&quot;]},{&quot;name&quot;:&quot;High&quot;,&quot;items&quot;:[&quot;b&quot;]}]', fixed = TRUE)
  plain <- .form_validate_fields(list(list(name = "g", type = "grouping", choices = c("a", "b"))))
  expect_false(grepl("ca-grp-presets", as.character(.form_field_input(plain[[1]], 1L)), fixed = TRUE))
})
