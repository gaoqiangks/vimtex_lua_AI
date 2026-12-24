# VimTeX Lua and upstream VimTeX with default settings

**2026-12-25** · [VimTeX Lua 05a27b4](https://github.com/gaoqiangks/vimtex_lua_AI/tree/05a27b4040e4a196326d42e0bfdb5279b7c93621)
· [Upstream c891395](https://github.com/lervag/vimtex/tree/c89139506868a121ef86757b3087970a0af4fa8c)
· [Samples and quartiles](comparison-05a27b4.csv)

This run compares the two plugins in **404 pairs of fresh Neovim processes**.
It also measures eight standalone bibliography exports. Each measurement
uses the defaults of the indicated revision. Both selected Lua for BibTeX.

Times are medians in **milliseconds per operation**. Paired cells list
**VimTeX Lua / upstream**. Cold means a new plugin cache. Warm means a new
process reusing the preceding process's plugin cache. Repeat calls happen
in the same process. Rows use warm runs unless marked cold.

## Opening a document

The timer starts before launching Neovim and ends after an explicit
headless redraw of the file. It includes filetype, indentation and syntax
initialization. It excludes terminal painting and process shutdown.

| Document | Cold · 6 pairs | Warm · 20 pairs |
|---|---:|---:|
| Five-line paper | 54.08 / 58.80 | 52.39 / 53.66 |
| Repository TOC book | 48.51 / 51.61 | 48.94 / 49.65 |
| minisurf · Linux ext4 | 67.54 / 120.92 | 56.09 / 97.10 |
| Lecture · Windows 9p mount | 83.11 / 140.94 | 80.17 / 130.06 |

Lua reached the first redraw sooner in all 40 warm pairs on the two real
projects. Startup was close on the small paper and the repository book.
The two real projects differ in content as well as storage, so the gap
between their times cannot be attributed to the filesystem alone.

## Project parsing and navigation

| Operation | minisurf | Lecture | Repository book |
|---|---:|---:|---:|
| First full parse after opening | 38.75 / 58.70 | 30.20 / 74.70 | 7.00 / 16.52 |
| Repeat full parse | 1.27 / 5.21 | 3.81 / 7.36 | 0.56 / 2.22 |
| Check preamble | 0.079 / 0.518 | 2.194 / 1.084 | 0.054 / 0.054 |
| Build table of contents | 232.71 / 385.90 | 87.38 / 172.40 | 46.72 / 126.67 |
| Repeat table of contents | 2.04 / 7.81 | 3.94 / 6.72 | 2.21 / 3.87 |
| Open an included chapter | 28.62 / 74.06 | 45.87 / 102.56 | — |
| Find surrounding environment in chapter | 0.162 / 1.796 | 0.173 / 1.649 | — |
| Reindent entire chapter | 164.47 / 3103.48 | 222.58 / 2888.86 | — |
| RSS increase during plugin load and open, MiB | 6.71 / 5.59 | 6.71 / 5.46 | 6.53 / 5.10 |
| Additional RSS during first full parse, MiB | 5.87 / 12.52 | 0.56 / 2.91 | 0.14 / 1.40 |

Lua used more resident memory during loading and less during full parsing.
For the lecture preamble, upstream checked the main file timestamp with a
time cutoff. Lua revalidated the signatures of included dependencies. This
extra work matters on the Windows mount.

We counted all TeX files on disk for each project, including the
last line of each file even when it lacked a trailing newline. The parser
follows the main file's includes, so its line count can differ.

| Project | TeX files | Lines on disk | Parsed lines | Preamble lines | TOC entries |
|---|---:|---:|---:|---:|---:|
| minisurf | 66 | 27,820 | 26,614 | 875 | 1,435 |
| Lecture | 9 | 6,526 | 5,998 | 726 | 259 |
| Repository book | 103 | 2,527 | 2,527 | 8 | 1,105 |

Parsed lines and preambles matched in order. TOC entries matched on title,
type, level, file, line and rank. Both chapter probes found the same
environment and delimiter positions. The 3,049 and 2,597 reindented lines
matched exactly.

## Command and environment completion

The editor-facing test runs both `omnifunc` phases for `\a`. It includes
transferring candidate data to Neovim. The native API tests call each
implementation directly with prefix `a`. Environment requests follow the
command requests, so both can reuse loaded package definitions.

| Operation | minisurf | Lecture | Repository book |
|---|---:|---:|---:|
| First command, cold · omnifunc | 146.59 / 562.71 | 178.04 / 500.80 | 90.40 / 139.48 |
| First command, warm · omnifunc | 75.04 / 89.34 | 47.21 / 120.97 | 10.07 / 29.14 |
| Repeat command · omnifunc | 0.652 / 20.876 | 4.052 / 33.407 | 1.122 / 5.622 |
| Repeat command · native | 0.450 / 21.749 | 3.959 / 33.861 | 0.827 / 5.258 |
| Command after InsertLeave · native | 23.02 / 21.67 | 12.29 / 33.29 | 1.78 / 5.31 |
| Repeat environment · native | 0.363 / 7.081 | 3.768 / 18.621 | 0.624 / 1.785 |

The candidate sets differed on both real projects. Lua returned two more
command words (113 vs 111 and 110 vs 108) and two fewer environment words
(9 vs 11) for the tested prefix. Order also varied. Both plugins returned
the same 32 commands and 3 environments on the repository book.

## Bibliographies

The three libraries are `test/common/huge.bib`, a private 2.20 MiB library
and 50,000 generated articles (9.90 MiB). All used Linux ext4. The first
`omnifunc` query asks for every candidate inside `\cite{}`. Filtering then
uses the first complete key, giving one result. Both phases of the editor
interface are timed, excluding popup rendering. The native API measurements
use separate processes and exclude the transfer of the results to the editor.

| Operation | 1,518 public | 4,442 real | 50,000 generated |
|---|---:|---:|---:|
| First full list, cold · omnifunc | 40.36 / 132.02 | 209.93 / 477.99 | 1045.94 / 3949.48 |
| Repeat full list in cold process · omnifunc | 1.56 / 2.26 | 6.45 / 6.98 | 79.23 / 65.79 |
| First full list after restart · omnifunc | 8.97 / 11.43 | 20.32 / 26.91 | 181.90 / 215.49 |
| Repeat full list after restart · omnifunc | 1.51 / 2.35 | 4.89 / 6.69 | 47.32 / 56.94 |
| Filter by full key · omnifunc | 0.478 / 3.719 | 0.827 / 6.424 | 7.542 / 68.708 |
| First full list after restart · native | 8.51 / 11.27 | 13.87 / 25.65 | 162.07 / 217.37 |
| Repeat full list · native | 0.893 / 2.249 | 1.531 / 5.843 | 25.018 / 64.195 |
| First parse of a separate copy | 27.79 / 43.65 | 167.94 / 196.57 | 976.12 / 1239.50 |
| Repeat parse of that copy | 1.05 / 42.99 | 3.99 / 205.61 | 34.96 / 1098.98 |
| First list RSS increase, cold · native, MiB | 5.96 / 7.57 | 19.96 / 28.53 | 116.12 / 132.96 |
| First list RSS increase, warm · native, MiB | 0.66 / 2.04 | 3.74 / 5.71 | 53.43 / 58.46 |

The cache state changes the result for repeated full lists. With 50,000
entries, Lua took longer on repeats in a process that had just built the
cache. It was faster on repeats after restarting with the cache populated.
The full-key filter was considerably cheaper than returning all 50,000
entries in Lua.

The ordered citation keys and single filtered results matched for all three
libraries. We also compared parsed key, type, title, author and year. The
private library had whitespace differences in 155 records, affecting 149
titles and 16 author fields with some overlap. Removing whitespace made
all five fields agree. The public and generated records matched exactly on
these fields.

### Exporting citations for submission

`:BibExport` took **46.45 ms** (median of eight fresh processes) to
export 100 distinct cited articles from 50,000 generated records. A main
document included ten chapters, a duplicate citation and commented-out
citations. Each run verified the default filename `ref-cited.bib` and
compared every byte with the expected output. Only the command was timed,
including project traversal and writing the file. This is a standalone Lua
measurement because upstream has no corresponding command.

## Editing, redraw and diagnostics

| Operation | VimTeX Lua | Upstream |
|---|---:|---:|
| Reindent repository thesis, 3,363 lines | 667.54 | 1795.83 |
| Reindent generated prose, 1,003 lines | 29.65 | 411.67 |
| Reindent verbatim fixture, 160 lines of code | 8.28 | 403.28 |
| Indent a line in align, 32 continuation rows | 0.295 | 1.441 |
| Same query, 128 rows | 0.127 | 4.281 |
| Same query, 512 rows | 0.122 | 16.384 |
| CursorMoved in plain text | 0.068 | 0.324 |
| CursorMoved at the same opening brace | 0.237 | 0.787 |
| Query inside inline math | 0.071 | 0.085 |
| Half-page scroll and redraw, thesis | 3.380 | 3.409 |
| Populate quickfix from 500 log errors | 12.26 | 20.00 |
| Complete 100 image paths on ext4 | 3.32 | 8.93 |
| Repeat on ext4 | 1.40 | 8.68 |
| Complete the same image layout on Windows 9p | 54.04 | 1611.35 |
| Repeat on Windows 9p | 53.57 | 1593.13 |

The two image fixtures use the same layout with one file per directory.
The large reindent gains on the real chapters apply to buffers where the
built-in listings rules have no matching code blocks. Verbatim regions and
custom syntax can require additional checks. The align tests query a single
line repeatedly. They do not measure reindenting the full block.

All final indentation lines, alignment values, image words and quickfix
rows matched. Quickfix compares filename, line, column, type and text. The
60 scroll samples checked window bounds and the first screen character.
The driver also checked that both plugins detected math mode and toggled
the bracket highlights at the expected cursor positions.

## Variability

The intervals below span the 25th to 75th percentiles of process samples.
The last column counts pairs in which VimTeX Lua had a lower time. The
[CSV](comparison-05a27b4.csv) gives the same statistics for every reported metric.

| Operation | VimTeX Lua, ms | Upstream, ms | Lua lower |
|---|---:|---:|---:|
| Small paper startup | 49.16–54.79 | 49.22–56.20 | 14/20 |
| minisurf startup | 55.30–57.27 | 96.61–98.05 | 20/20 |
| Lecture startup | 79.06–81.05 | 128.56–131.60 | 20/20 |
| minisurf reindent | 161.63–167.53 | 3085.07–3157.21 | 8/8 |
| Lecture reindent | 219.79–225.18 | 2867.84–2914.04 | 8/8 |
| Lecture preamble | 2.14–2.27 | 0.97–1.10 | 0/8 |
| Cold command completion, minisurf | 145.90–149.65 | 561.87–563.81 | 4/4 |
| First list after restart, 50,000 entries | 176.57–192.65 | 209.50–229.58 | 8/8 |
| Thesis scroll and redraw | 3.25–3.42 | 3.39–3.49 | 6/8 |

## Method

- Tested on AMD Ryzen AI Max+ PRO 395, WSL2 Linux 6.18.58.1 x86-64,
  Neovim 0.13.0 Release, LuaJIT 2.1.1795877850 and Kpathsea 6.4.2.
  The two plugin trees were on tmpfs. Real projects used temporary source
  copies on ext4 and Windows 9p. No private source rows or keys are published.
- Each pair runs serially, Lua first in odd pairs and upstream first in even
  pairs. Each side uses a new Neovim process and separate XDG directories
  per workload. Warm runs follow the last cold pair or one untimed pair.
  Resetting plugin caches leaves the operating system's page cache intact.
- Startup has six cold and 20 warm pairs per input. The other paired tests
  have eight warm pairs and, where cold results are reported, four cold pairs.
  Small differences can reflect host load. No overall speedup is computed.
- The [runner](compare.py) starts `nvim --clean --headless -n -i NONE`.
  Startup uses Linux monotonic timestamps. Other workloads run the
  [driver](compare.lua) via `-l` with filetype plugins, indentation and
  syntax enabled. It checks the project root, syntax, indentation, omnifunc
  and default BibTeX backend. The driver sets no VimTeX options. Folding
  defaults to off. No TeX compilation, PDF viewer, LSP or external
  completion framework is part of the timings.
- Native calls are timed in their own language. Repeats are means within
  a process, including four TeX parses or citation lists, three TOC calls,
  five command completions, six full-key queries, 200 environment lookups
  or 60 scroll steps. Checks on returned data use the final result of a
  batch. RSS changes come from `/proc/self/status` with results retained.
  They can reflect allocator reuse and do not measure peak memory.
- The CSV lists samples in execution order separated by `|`. Corresponding
  positions form pairs. Each workload can produce multiple metrics from the
  same processes. The export row has only Lua samples. `upstream_over_lua`
  divides the upstream median by the Lua median before rounding. Quartiles use
  linear interpolation across the ordered samples. In the project case,
  `load`, `open` and `start` time plugin sourcing, opening the file and their
  sum inside the driver. Only `startup` includes spawning the process.

## Reproduce

Use Linux with Python 3.10+, Neovim, `kpsewhich` and `latexmk` available.
Run from the checkout containing these scripts. Set `lua` and `upstream`
to the two runtime directories pinned above. The public examples below
use repository fixtures and generated data. Set `work` to an existing
directory on the filesystem to test. The results directory is new on
each run. Timed inputs for `:BibExport` are created by the
[standalone driver](export.lua).

```bash
set -eu
lua=/path/to/05a27b4
upstream=/path/to/c891395
work="$HOME"
out=$(mktemp -d)
bench=test/test-performance/compare.py
run_case() {
  local label="$1" cold="$2" pairs="$3"
  shift 3
  python3 "$bench" "$upstream" --lua "$lua" --workdir "$work" \
    --out "$out/$label.json" --cold "$cold" --pairs "$pairs" "$@"
}

book="$lua/test/test-toc-speed/main.tex"
run_case book-start 6 20 --main "$book" --only startup
run_case book-core 4 8 --main "$book" --only project completion omni
run_case book-toc 0 8 --main "$book" --only toc
run_case bib-small 4 8 --only cite_omni bib
run_case bib-large 4 8 --entries 50000 --only cite_omni bib
run_case editor 0 8 --only prose verbatim thesis editing scroll log images
for i in {1..8}; do
  TMPDIR="$work" nvim --clean --headless -n -i NONE \
    -l test/test-performance/export.lua "$lua"
done > "$out/export.jsonl"
```

For the Windows image run, set `work` to a writable directory on the
Windows mount and run `run_case windows 0 8 --only images`. Use local copies
of your own documents for the private workloads. The chapter should be
included by the main file and contain an equation, align, enumerate or
itemize environment. Give each project its own `tag`.

```bash
main=/path/to/project/main.tex
chapter=/path/to/project/chapter.tex
tag=project
run_case "$tag-start" 6 20 --main "$main" --only startup
run_case "$tag-core" 4 8 --main "$main" --only project completion omni
run_case "$tag-chapter" 0 8 --main "$main" --chapter "$chapter" \
  --only toc chapter indent
work="$HOME"
run_case bib-real 4 8 --bib /path/to/library.bib --only cite_omni bib
run_case small-start 6 20 --main /path/to/five-line-paper.tex --only startup
```

The small paper used the same five-line structure as the bibliography
fixture in `compare.py`. Timings will vary with the files, host, installed
TeX packages, Neovim build and filesystem. User configurations can add
substantial startup or completion work.
