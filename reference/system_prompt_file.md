# A custom system prompt read from a file

Pass to `codeagent_client(system_prompt =)` to replace codeagent's
built-in guidance with the contents of a file, like a character string
does. Mirrors the Agent SDK's `{type: "file", path: ...}` form. The file
is read when the client is created; a relative path is resolved against
`cwd`.

## Usage

``` r
system_prompt_file(path)
```

## Arguments

- path:

  Character(1). Path to a text or markdown file.

## Value

An object of class `codeagent_system_prompt_file`.

## Examples

``` r
system_prompt_file("agent/prompt.md")
#> $type
#> [1] "file"
#> 
#> $path
#> [1] "agent/prompt.md"
#> 
#> attr(,"class")
#> [1] "codeagent_system_prompt_file"
```
