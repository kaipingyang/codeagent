# codeagent's own system prompt, with text appended

Pass to `codeagent_client(system_prompt =)` to keep codeagent's built-in
guidance (tone, task and tool instructions, safety) and add your own
instructions after it. Mirrors the Claude Agent SDK's preset form
(`{type: "preset", preset: "claude_code", append: ...}`).

## Usage

``` r
system_prompt_preset(append = NULL, preset = "codeagent")
```

## Arguments

- append:

  Character or `NULL`. Text added after codeagent's prompt; a character
  vector is joined with blank lines.

- preset:

  Character(1). `"codeagent"` (default). `"claude_code"` is accepted as
  an alias, so options written for the Agent SDK work unchanged.

## Value

An object of class `codeagent_system_prompt_preset`.

## Details

Project instructions (`CLAUDE.md`, rules) are not part of this choice:
they are loaded according to `setting_sources`, whichever system prompt
is used.

## Examples

``` r
system_prompt_preset(append = "Answer in Chinese.")
#> $type
#> [1] "preset"
#> 
#> $preset
#> [1] "codeagent"
#> 
#> $append
#> [1] "Answer in Chinese."
#> 
#> attr(,"class")
#> [1] "codeagent_system_prompt_preset"
```
