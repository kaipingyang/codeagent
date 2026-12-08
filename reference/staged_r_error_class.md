# Failure class of a real-data run

The only thing the model learns about a failure on the real data: one of
`"timeout"`, `"too_large"`, `"missing_column"`, `"empty_result"`,
`"type_error"`, `"other"`. The message itself is never passed on: it may
carry values.

## Usage

``` r
staged_r_error_class(error)
```

## Arguments

- error:

  Character(1). The error message, or a class a host already set.

## Value

Character(1).
