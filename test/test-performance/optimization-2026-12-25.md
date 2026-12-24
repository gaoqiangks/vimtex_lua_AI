# Completion and indentation follow-up, 2026-12-25

The [original comparison](upstream-2026-12-25.md) identified slow first
completions and two expensive chapter reindents. This follow-up measures
the changes against Lua `3bcbd37` and upstream VimTeX `c891395` in separate
paired runs. See [individual samples](optimization-2026-12-25.csv).

## Changes from the previous Lua revision

Times are median milliseconds per operation. All completion rows use both
phases of Neovim's `omnifunc`, including the conversion to editor values.
Cold runs start with empty plugin caches. Warm runs start a fresh process
with populated caches. Repeats stay in the same process.

| Operation | Before | After | Pairs |
|---|---:|---:|---:|
| First command, cold, minisurf | 1353.45 | 161.18 | 4 |
| First command, cold, lecture | 1299.38 | 151.61 | 4 |
| First command, warm, minisurf | 74.05 | 69.47 | 6 |
| First command, warm, lecture | 49.76 | 46.93 | 6 |
| First citation list, cold, 4,442 entries | 147.80 | 168.85 | 4 |
| First citation list, warm, 4,442 entries | 133.38 | 12.07 | 6 |
| Repeat full list, warm, 4,442 entries | 5.82 | 2.85 | 6 |
| First citation list, cold, 50,000 entries | 1255.75 | 1100.76 | 4 |
| First citation list, warm, 50,000 entries | 1250.06 | 187.85 | 6 |
| Repeat full list, warm, 50,000 entries | 94.64 | 45.98 | 6 |
| Repeat full-key query, warm, 50,000 entries | 12.88 | 8.30 | 6 |
| Indent 3,049 lines, minisurf | 3123.16 | 160.24 | 6 |
| Indent 2,597 lines, lecture | 2549.80 | 220.15 | 6 |
| Check lecture preamble, Windows mount | 2.58 | 2.13 | 12 |
| Startup through first redraw, warm, minisurf | 60.42 | 60.56 | 12 |
| Startup through first redraw, warm, lecture | 80.26 | 81.68 | 12 |

The first list with the real library and an empty cache took 21 ms longer.
The new code writes the formatted candidates to disk during this operation.
In a separate native API test, RSS growth for the same library rose from
17.68 to 20.00 MiB when cold and fell from 17.56 to 3.74 MiB when warm.
Startup changed little. The small verbatim fixture took 8.40 ms vs 7.73 ms
over four warm pairs. Small differences are sensitive to host load.

## Independent comparison with upstream defaults

Both plugins selected the Lua BibTeX backend. The absolute numbers differ
between runs, so compare implementations within a row.

| Operation | Upstream | Optimized Lua | Pairs |
|---|---:|---:|---:|
| First command, cold, minisurf | 586.91 | 156.50 | 4 |
| First command, cold, lecture | 492.49 | 176.15 | 4 |
| First citation list, cold, 4,442 entries | 459.36 | 170.06 | 4 |
| First citation list, warm, 4,442 entries | 23.86 | 16.91 | 6 |
| First citation list, cold, 50,000 entries | 3907.57 | 1059.34 | 4 |
| First citation list, warm, 50,000 entries | 213.04 | 183.68 | 6 |
| Repeat full list, warm, 50,000 entries | 58.50 | 42.66 | 6 |
| Repeat full-key query, warm, 50,000 entries | 67.31 | 7.27 | 6 |

The 50,000-entry list was faster in five of six warm first-call pairs.
In cold processes the repeat full list took 74.08 ms vs 67.13 ms upstream.
The two versions split those four pairs evenly.

## How the optimizations work

- Missing package names are resolved together. A separate trace on each
  project recorded one `kpsewhich` invocation for 18 names, down from 18
  invocations. Cached runs made none. Names with paths or ambiguous output
  use individual lookups.
- Each external bibliography has a shared JSON cache under
  `g:vimtex_cache_root`. It stores display and matching strings, including
  citation keys, titles and authors. Validation covers the file metadata,
  parser backend and formatting options. Inline `\bibitem` entries remain
  project-local. Use `:VimtexClearCache bibcomplete` to remove the shared
  candidates, or set `g:vimtex_cache_persistent = 0` to disable persistence.
  JSON is read directly and published by renaming a complete temporary file.
- The Vimscript bridge already copies completion results. Only Lua callers
  and paths that modify candidates require the extra defensive copy.
- Large whole-buffer indentation passes can now recognize the built-in
  `listings` definitions when a chapter contains no listings. Actual code
  blocks, custom rules, nested languages and sync rules retain the syntax
  checks. TikZ synchronization is needed only if a picture can be present.
- The Windows mount reuses parallel file checks for preamble dependencies.
  Each request still validates all dependencies of a cache hit. A failed
  request falls back to a synchronous check. A separate regression test
  exposed a missing-input path issue which was fixed after the timing run.

## Validation and reproduction

The 146 pairs used the same machine and [protocol](upstream-2026-12-25.md#protocol)
as the original comparison. Neovim 0.13.0 ran one process at a time with
alternating order, isolated caches and default VimTeX settings. The CSV
lists the reference first, with the optimized runtime first to execute in
odd-numbered pairs. It uses `|` to separate samples. The two projects and
4,442-entry bibliography are private. The 50,000 articles are generated.

Citation keys and their order agreed throughout. The two Lua revisions
returned the same command words, with ordering differences between processes.
The two extra commands compared with upstream remain. Reindented text
matched line for line. A separate comparison checked five candidate fields
under two configurations, and indentation with inline code, custom syntax,
TikZ, verbatim, minted and listings.

The performance tests passed on Neovim 0.10.4 and 0.13.0. On 0.13.0, both
Lua revisions passed 60 of 65 top-level test groups in clean temporary
copies. Both additionally passed `test-getfile` and `test-quickfix-fix-path`
once the missing logs were supplied. The same three groups still failed
on each revision, `test-quickfix`, `test-textobj-targets` and `test-toc`.
Their fixture issues are described in the [earlier audit](audit-2026-12-25.md#validation).

```sh
make -C test/test-performance
bench=test/test-performance/compare.py
ref=/path/to/3bcbd37
python3 "$bench" "$ref" --only cite_omni --entries 50000 \
  --workdir "$HOME" --cold 4 --pairs 6 --out large.json
python3 "$bench" "$ref" --main /path/to/project/main.tex \
  --only omni --cold 4 --pairs 6 --out command.json
python3 "$bench" "$ref" --main /path/to/project/main.tex \
  --chapter /path/to/project/chapter.tex --only indent --pairs 6 --out indent.json
```

Set `ref` to an upstream checkout for the second comparison. The runner's
JSON retains its original `upstream` label for either reference runtime.
