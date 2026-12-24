> [!IMPORTANT]
>
> **This project is AI-generated.** It is an experimental Lua rewrite of
> [VimTeX](https://github.com/lervag/vimtex), produced and optimized with AI.
> It is fully compatible with the configuration syntax of `lervag/vimtex`, so
> existing VimTeX configuration can be used without modification.
> It is not the official VimTeX distribution and is not maintained by the
> upstream VimTeX project.

# VimTeX Lua

VimTeX Lua is a [Neovim](https://neovim.io/) filetype and syntax plugin for
LaTeX files. It preserves the VimTeX workflow while moving its runtime to Lua
and optimizing frequently used parsing and editing paths.

## Performance

The [latest measurements](test/test-performance/optimization-2026-12-25.md)
compare the optimized runtime with both the previous Lua revision and
upstream VimTeX using default settings. On two real projects, the first
command completion with an empty cache took about 0.16 seconds, down from
1.3 seconds. Reindenting the two chapters took 91–95% less time. With
50,000 generated references, the first citation list after restarting
Neovim took 188 ms, down from 1,250 ms.

The [earlier upstream comparison](test/test-performance/upstream-2026-12-25.md)
also covers startup, project parsing, navigation, diagnostics and graphics.

In the [comparison between Lua revisions](test/test-performance/audit-2026-12-25.md#follow-up-measurements),
reindenting a 3,363-line thesis took 47% less time than at `3249364`. On a WSL
Windows mount, rebuilding command candidates took 64% less time and filtered
citation completion took 57% less time. The [first round](test/test-performance/audit-2026-12-25.md#first-round)
also covers folding and quickfix performance.

The [2026-11-30 performance audit](test/test-performance/audit-2026-11-30.md)
measures editing latency, startup, and completion on Linux and Windows-mounted
projects. The [follow-up measurements](test/test-performance/audit-2026-11-30.md#implemented-follow-up)
cover the shipped improvements to indentation, folding, TOC construction and
file completion on WSL Windows mounts.

For a reproducible comparison of this implementation before and after the
2026-10-19 performance audit, including cache-invalidation regression tests,
see [the audit and benchmark instructions](test/test-performance/README.md).

<details>
<summary>Historical comparison with upstream on Neovim 0.12.4 (August 2026)</summary>

The following benchmarks compare this Lua implementation with the upstream
Vimscript implementation installed on the same machine. The startup and TeX
parser rows were rerun on 2026-08-09 with Lua commit `ddbe380`, upstream
VimTeX commit `853eb587`, Neovim 0.12.4, and a minimal configuration. The
compiler, viewer, and folding were disabled; filetype plugins and syntax
highlighting were enabled. Two real multi-file projects were tested:

- `minisurf`: 66 TeX files, 27,733 lines, a 971-line main file, and 53
  `\input` directives.
- `functional-analysis-lecture`: 9 TeX files and 6,526 lines, stored on a
  Windows-mounted OneDrive filesystem under WSL.

| Project and benchmark | Lua implementation | Vimscript implementation | Result |
|---|---:|---:|---:|
| `minisurf`: startup median (20 runs) | 32.38 ms | 853.96 ms | 26.38x faster |
| `minisurf`: parse the complete included project | 27.64 ms | 179.89 ms | 6.51x faster |
| `minisurf`: memory growth during project parsing | 4.8 MiB | 15.9 MiB | about 70% lower |
| `minisurf`: cached project parse | 1.95 ms | 51.34 ms | 26.33x faster |
| `minisurf`: build the 1,436-entry table of contents | 470.6 ms | 1,202.7 ms | 2.56x faster |
| `minisurf`: find an environment in a 3,048-line file | 0.0127 ms/call | 1.033 ms/call | about 81x faster |
| `minisurf`: environment completion, first call with a warm package cache | 44.8 ms | 151.7 ms | 3.39x faster |
| `minisurf`: environment completion, repeated call | 0.018 ms | 4.22 ms | about 236x faster |
| `minisurf`: command completion, repeated call | 0.060 ms | 14.92 ms | about 249x faster |
| `minisurf`: indent a 3,048-line file | 2,526.7 ms | 3,435.4 ms | 1.36x faster |
| Lecture: startup median (20 runs) | 123.18 ms | 1,423.98 ms | 11.56x faster |
| Lecture: parse the complete included project | 83.40 ms | 232.95 ms | 2.79x faster |
| Lecture: memory growth during project parsing | 0.58 MiB | 4.13 MiB | about 86% lower |
| Lecture: cached project parse | 18.49 ms | 34.54 ms | 1.87x faster |
| Lecture: build the 259-entry table of contents | 137.8 ms | 375.1 ms | 2.72x faster |
| Lecture: find an environment in a 2,597-line file | 0.0103 ms/call | 1.190 ms/call | about 116x faster |
| Lecture: environment completion, first call with a warm package cache | 34.7 ms | 119.1 ms | 3.43x faster |
| Lecture: environment completion, repeated call | 0.018 ms | 3.61 ms | about 196x faster |
| Lecture: command completion, repeated call | 0.068 ms | 13.45 ms | about 199x faster |
| Lecture: indent a 2,597-line file | 2,784.2 ms | 3,186.5 ms | 1.14x faster |
| Parse a 2.2 MiB, 4,515-entry BibTeX file | 86.1 ms | 3,142.7 ms | 36.5x faster |
| Repeated completion from that BibTeX file | 3.54 ms | 6.29 ms | 1.78x faster |

The rerun startup figures are medians of 20 measured runs after three warm-up
runs. On `minisurf`, the means were 32.50 +/- 1.16 ms for Lua and 915.29 +/-
92.03 ms for Vimscript; on the lecture project they were 124.86 +/- 6.32 ms
and 1,445.53 +/- 144.85 ms. Project parsing figures are means of ten clean
Neovim processes. The corresponding standard deviations were 4.72/3.81 ms
for the full `minisurf` parse, 0.13/1.10 ms for its cached parse, 9.89/15.45 ms
for the full lecture parse, and 1.88/2.49 ms for its cached parse (Lua/Vimscript).
Both implementations returned the same 26,576 included lines for `minisurf`
and 5,998 included lines for the lecture project. They also produced the same
TOC entry counts, normalized TOC content, BibTeX entries, and quickfix entry
counts. Surrounding-environment figures use 5,000 post-warm-up calls at nested
environments in the largest representative files.
Completion timings use a populated persistent package cache, as expected after
the first completion request following installation. The first-call rows still
start in a new Neovim process; the repeated-call rows are the mean of 500 calls
in that process. The Lua implementation additionally caches the combined
project candidates in memory and invalidates them on TeX edits and writes.

Syntax redraw was 1.20x faster on `minisurf` and effectively tied on the
lecture project. LaTeX log parsing was 1.05x and 1.17x faster, respectively.
These paths are dominated by Neovim's native syntax and `errorformat`
machinery, so they provide less opportunity for Lua-side optimization.

The lecture project is stored on `/mnt/c`, where WSL filesystem metadata and
small-file reads are substantially slower than on the native Linux filesystem.
These numbers intentionally retain that real-world placement. `minisurf` is
stored on the native WSL filesystem. Startup includes installing VimTeX's
buffer-local syntax rules; it does not include a user configuration, session
manager, completion framework, compiler process, or PDF viewer.

The Lua implementation is substantially faster and uses less transient memory
when parsing the complete project. Environment lookup uses a bounded,
bidirectional chunk scanner: it searches outward from the cursor and normally
reads only the lines between the cursor and the matching delimiters, instead
of scanning the complete buffer. Results will vary with the document, machine,
Neovim version, cursor position, and configuration. A complete user
configuration may spend much of its startup time in session management, fuzzy
finding, completion, LSP, or other plugins, so end-to-end startup gains can be
smaller than this isolated VimTeX comparison.

</details>

[![Gitter](https://badges.gitter.im/vimtex-chat/community.svg)](https://gitter.im/vimtex-chat/community?utm_source=badge&utm_medium=badge&utm_campaign=pr-badge)
![CI tests](https://github.com/lervag/vimtex/workflows/CI%20tests/badge.svg)
[![Donate](https://img.shields.io/badge/Donate-PayPal-green.svg)](https://www.paypal.com/cgi-bin/webscr?cmd=_s-xclick&hosted_button_id=5N4MFVXN7U8NW)

## Table of contents

<!-- START doctoc generated TOC please keep comment here to allow auto update -->
<!-- DON'T EDIT THIS SECTION, INSTEAD RE-RUN doctoc TO UPDATE -->


- [Performance](#performance)
- [Requirements](#requirements)
- [Installation](#installation)
- [Configuration](#configuration)
- [Quick Start](#quick-start)
  - [Tutorial](#tutorial)
  - [Documentation](#documentation)
- [Screenshots](#screenshots)
  - [GIFs](#gifs)
- [Features](#features)
- [Other relevant plugins](#other-relevant-plugins)
  - [Linting and syntax checking](#linting-and-syntax-checking)
  - [Snippets and templates](#snippets-and-templates)
  - [Tag navigation](#tag-navigation)
- [Alternatives](#alternatives)

<!-- END doctoc generated TOC please keep comment here to allow auto update -->

## Requirements

VimTeX Lua requires Neovim 0.10 or later with its built-in Lua runtime.
The upstream VimTeX version requirements and release tags do not apply to
this rewrite.

Some features require external tools. For example, the default compiler backend
relies on [latexmk](https://www.cantab.net/users/johncollins/latexmk/index.html).
Users are encouraged to read the requirements section in the
[documentation](doc/vimtex.txt) (`:h vimtex-requirements`).

## Installation

There are a lot of methods for installing plugins.
The following explains the most common and popular approaches.

> [!WARNING]
>
> Many plugin managers provide mechanisms to lazy load plugins. Please don't
> use this for VimTeX! VimTeX is already lazy loaded by virtue of being
> a filetype plugin and by using the autoload mechanisms. There is therefore
> nothing to gain by forcing VimTeX to lazily load through the plugin manager.
> In fact, doing it will _break_ the inverse-search mechanism, which relies on
> a _global_ command (`:VimtexInverseSearch`).

### lazy.nvim

In Neovim, [lazy.nvim](https://github.com/folke/lazy.nvim) is probably the most popular plugin manager.
To install VimTeX, add a plugin spec similar to this:

```lua
{
  "lervag/vimtex",
  lazy = false,     -- we don't want to lazy load VimTeX
  -- tag = "v2.15", -- uncomment to pin to a specific release
  init = function()
    -- VimTeX configuration goes here, e.g.
    vim.g.vimtex_view_method = "zathura"
  end
}
```

VimTeX is mostly implemented with Vimscript and is configured with the
classical vimscript variable convention like `g:vimtex_OPTION_NAME`. Nowadays,
Neovim is often configured with Lua, thus some users may be interested in
reading `:help lua-vimscript`.

### vim-plug

If you use [vim-plug](https://github.com/junegunn/vim-plug), then add *one* of the following lines to your configuration.
The first will use the latest versions from the `master` branch, whereas the second will pin to a release tag.

```vim
Plug 'lervag/vimtex'
Plug 'lervag/vimtex', { 'tag': 'v2.15' }
```

### Other

There are many other plugin managers out there.
They are typically well documented, and it should be straightforward to extrapolate the above snippets.

> [!NOTE]
>
> If you use the built-in package feature, then:
>
> - Make sure to read and understand the package feature: `:help package`!
> - Use the `/pack/foo/start` subdirectory to make sure the filetype plugin is
>   automatically loaded for the `tex` filetypes.
> - Helptags are not generated automatically. Run `:helptags` to generate them.
> - Please note that by default Vim puts custom `/start/` plugin directories at
>   the end of the `&runtimepath`. This means the built in filetype plugin is
>   loaded, which prevents VimTeX from loading. See
>   [#1413](https://github.com/lervag/vimtex/issues/1413) for two suggested
>   solutions to this. To see which scripts are loaded and in which order, use
>   `:scriptnames`.
> - For more information on how to use the Vim native package solution, see
>   [here](https://vi.stackexchange.com/questions/9522/what-is-the-vim8-package-feature-and-how-should-i-use-it)
>   and [here](https://shapeshed.com/vim-packages/).

## Configuration

After installing VimTeX, you should edit your `.vimrc` file or `init.vim` file
to configure VimTeX to your liking. Users should read the documentation to
learn the various configuration possibilities, but the below is a simple
overview of some of the main aspects.

This Lua implementation also provides optional compiler and clean
notifications. Enable them with `let g:vimtex_notify_enabled = 1` (or
`vim.g.vimtex_notify_enabled = 1` in Lua), and toggle them at runtime with
`:VimtexNotifyToggle`. See `:help g:vimtex_notify` for spinner, timeout, and
per-event controls. `nvim-notify` is used when available; otherwise the feature
falls back to Neovim's built-in notification function.

Compiler progress is also available as a project-aware lualine component. It
keeps working across tab changes and does not alter the notification window:

```lua
require("lualine").setup({
  sections = {
    lualine_x = { require("vimtex.lualine").component() },
  },
})
```

It displays an animated `Compiling` indicator followed by the final error and
warning counts. See `:help g:vimtex_lualine` for customization.

> [!CAUTION]
>
> **PLEASE** don't just copy this without reading the comments!

```vim
" This is necessary for VimTeX to load properly. The "indent" is optional.
" Note: Most plugin managers will do this automatically!
filetype plugin indent on

" This enables Vim's and neovim's syntax-related features. Without this, some
" VimTeX features will not work (see ":help vimtex-requirements" for more
" info).
" Note: Most plugin managers will do this automatically!
syntax enable

" Viewer options: One may configure the viewer either by specifying a built-in
" viewer method:
let g:vimtex_view_method = 'zathura'

" Or with a generic interface:
let g:vimtex_view_general_viewer = 'okular'
let g:vimtex_view_general_options = '--unique file:@pdf\#src:@line@tex'

" VimTeX uses latexmk as the default compiler backend. If you use it, which is
" strongly recommended, you probably don't need to configure anything. If you
" want another compiler backend, you can change it as follows. The list of
" supported backends and further explanation is provided in the documentation,
" see ":help vimtex-compiler".
let g:vimtex_compiler_method = 'latexrun'

" Most VimTeX mappings rely on localleader and this can be changed with the
" following line. The default is usually fine and is the symbol "\".
let maplocalleader = ","
```

## Quick Start

The following video shows how to use VimTeX's main features (credits:
[@DustyTopology](https://github.com/DustyTopology) from
[#1946](https://github.com/lervag/vimtex/issues/1946#issuecomment-846345095)).
The example LaTeX file used in the video is available under
[`test/example-quick-start/main.tex`](test/example-quick-start/main.tex) and it
may be instructive to copy the file and play with it to learn some of these
basic functions.

https://user-images.githubusercontent.com/66584581/119213849-1b7d4080-ba77-11eb-8a31-7ff7b9a4a020.mp4

> [!TIP]
>
> If the compiler or the viewer doesn't start properly, one may type
> `<localleader>li` to view the system commands that were executed to start
> them. To inspect the compiler output, use `<localleader>lo`.

### Tutorial

Both new and experienced users are encouraged to read the excellent guide by
@ejmastnak: [Getting started with the VimTeX plugin](https://ejmastnak.com/tutorials/vim-latex/vimtex/).
The guide covers all the fundamentals of setting up a VimTeX-based LaTeX
workflow, including usage of the VimTeX plugin, compilation, setting up forward
and inverse search with a PDF reader, and Vimscript tools for user-specific
customization.

### Documentation

Users are of course _strongly_ encouraged to read the documentation, at least
the introduction, to learn about the different features and possibilities
provided by VimTeX (see [`:h vimtex`](doc/vimtex.txt)). Advanced users and
potential developers may also be interested in reading the supplementary
documents:

* [CONTRIBUTING.md](CONTRIBUTING.md)
* [DOCUMENTATION.md](DOCUMENTATION.md)

## Screenshots

Here is an example of the syntax highlighting provided by VimTeX. The conceal
feature is active on the right-hand side split. The example is made by
@DustyTopology with the
[vim-colors-xcode](https://github.com/arzg/vim-colors-xcode) colorscheme with
some minor adjustments [described
here](https://github.com/lervag/vimtex/issues/1946#issuecomment-843674951).

![Syntax example](https://github.com/lervag/vimtex-media/blob/main/img/syntax.png)

### GIFs

See the file [VISUALS.md](VISUALS.md) for screencast-style GIFs demonstrating
VimTeX's core motions, text-editing commands, and text objects.

## Features

Below is a list of features offered by VimTeX. The features are accessible as
both commands and mappings. The mappings generally start with `<localleader>l`,
but if desired one can disable default mappings to define custom mappings. 
Nearly all features are enabled by default, but each feature may be disabled if
desired. The two exceptions are code folding and formating, which are disabled
by default and must be manually enabled.

- Document compilation with
  [latexmk](https://www.cantab.net/users/johncollins/latexmk/index.html),
  [latexrun](https://github.com/aclements/latexrun),
  [tectonic](https://tectonic-typesetting.github.io), or
  [arara](https://github.com/cereda/arara)
- LaTeX log parsing for quickfix entries using
  - internal method
  - [pplatex](https://github.com/stefanhepp/pplatex)
- Compilation of selected part of document
- Export the cited entries for submission with `:VimtexBibExport` or its
  alias `:BibExport`. A project using `ref.bib` writes `ref-cited.bib` in
  the project root. Use
  `:VimtexBibExport submission.bib` to choose a name, or
  `:VimtexBibExport! submission.bib` to replace an earlier export. See
  `:help :VimtexBibExport` for multiple libraries and citation dependencies.
- Live preview of math and `tikz-cd` diagrams under the cursor with
  `:VimtexPreviewToggle` (Neovim 0.13+, see `:help vimtex-preview`)
- Support for several PDF viewers with forward search
  - [Lektra](https://dheerajshenoy.github.io/lektra/)
  - [MuPDF](http://www.mupdf.com/)
  - [Okular](https://okular.kde.org/)
  - [qpdfview](https://launchpad.net/qpdfview)
  - [Skim](http://skim-app.sourceforge.net/)
  - [SumatraPDF](http://www.sumatrapdfreader.org/free-pdf-reader.html)
  - [TeXShop](https://pages.uoregon.edu/koch/texshop/)
  - [Zathura](https://pwmt.org/projects/zathura/)
  - Other viewers are supported through a general interface
- Completion of
  - citations
  - labels, including `\zcref` and `\zcpageref`
  - commands
  - file names for figures, input/include, includepdf, includestandalone
  - glossary entries
  - package and documentclass names based on available `.sty` and `.cls` files
- Document navigation through
  - table of contents
  - table of labels
  - proper settings for `'include'`, `'includeexpr'`, `'suffixesadd'` and
    `'define'`, which among other things
    - allow `:h include-search` and `:h definition-search`
    - give enhanced `gf` command
- Easy access to (online) documentation of packages
- Word count (through `texcount`)
- Motions ([link to GIF demonstrations](VISUALS.md#motion-commands))
  - Move between section boundaries with `[[`, `[]`, `][`, and `]]`
  - Move between environment boundaries with `[m`, `[M`, `]m`, and `]M`
  - Move between math environment boundaries with `[n`, `[N`, `]n`, and `]N`
  - Move between frame environment boundaries with `[r`, `[R`, `]r`, and `]R`
  - Move between comment boundaries with `[*` and `]*`
  - Move between matching delimiters with `%`
- Text objects ([link to GIF demonstrations](VISUALS.md#text-objects))
  - `ic ac` Commands
  - `id ad` Delimiters
  - `ie ae` LaTeX environments
  - `i$ a$` Math environments
  - `iP aP` Sections
  - `im am` Items
- Other mappings ([link to GIF demonstrations](VISUALS.md#deleting-surrounding-latex-content))
  - Delete the surrounding command, environment or delimiter with
    `dsc`/`dse`/`ds$`/`dsd`
  - Change the surrounding command, environment or delimiter with
    `csc`/`cse`/`cs$`/`csd`
  - Toggle between complementary environments with `tse` (see [v2.16 release notes](https://github.com/lervag/vimtex/releases/tag/v2.16))
  - Toggle starred command or environment with `tsc`/`tss`
  - Toggle inline and displaymath with `ts$`
  - Toggle between e.g. `()` and `\left(\right)` with `tsd`
  - Toggle (inline) fractions with `tsf`
  - Toggle line-break macro `\\` with `tsb`
  - Close the current environment/delimiter in insert mode with `]]`
  - Add `\left ... \right)` modifiers to surrounding delimiters with `<F8>`
  - Insert new command with `<F7>`
  - Convenient insert mode mappings for faster typing of e.g. maths
  - Context menu on citations (e.g. `\cite{...}`) mapped to `<cr>`
- Improved folding (`:h 'foldexpr'`)
- Improved indentation (`:h 'indentexpr'`)
- Syntax highlighting
  - A consistent core syntax specification
  - General syntax highlighting for several popular LaTeX packages
  - Nested syntax highlighting for several popular LaTeX packages
  - Highlight matching delimiters
- Support for multi-file project packages
  - [import](http://ctan.uib.no/macros/latex/contrib/import/import.pdf)
  - [subfiles](http://ctan.uib.no/macros/latex/contrib/subfiles/subfiles.pdf)

See the documentation for a thorough introduction to VimTeX (e.g. `:h vimtex`).

## Other relevant plugins

Even though VimTeX provides a lot of nice features for working with LaTeX
documents, there are several features that are better served by other,
dedicated plugins. For a more detailed listing of these, please see [`:help
vimtex-and-friends`](doc/vimtex.txt#L540).

### Linting and syntax checking

  * [ale](https://github.com/w0rp/ale)
  * [neomake](https://github.com/neomake/neomake)
  * [syntastic](https://github.com/vim-syntastic/syntastic)

### Snippets and templates

  * [UltiSnips](https://github.com/SirVer/ultisnips)
  * [neosnippet](https://github.com/Shougo/neosnippet.vim)

### Tag navigation

  * [vim-gutentags](https://github.com/ludovicchabant/vim-gutentags)

## Alternatives

The following are some alternative LaTeX plugins for Vim:

* [LaTeX-Suite](http://vim-latex.sourceforge.net)

    The main difference between VimTeX and LaTeX-Suite (aka vim-latex) is
    probably that VimTeX does not try to implement a full fledged IDE for LaTeX
    inside Vim. E.g.:

    * VimTeX does not provide a full snippet feature, because this is better
      handled by [UltiSnips](https://github.com/SirVer/ultisnips) or
      [neosnippet](https://github.com/Shougo/neosnippet.vim) or similar snippet
      engines.
    * VimTeX builds upon Vim principles: It provides text objects for
      environments, inline math, it provides motions for sections and
      paragraphs
    * VimTeX uses `latexmk`, `latexrun`, `tectonic` or `arara` for compilation
      with a callback feature to get instant feedback on compilation errors
    * VimTeX is very modular: if you don't like a feature, you can turn it off.

* [TexMagic.nvim](https://github.com/jakewvincent/texmagic.nvim)

    "A simple, lightweight Neovim plugin that facilitates LaTeX build engine
    selection via magic comments. It is designed with the TexLab LSP server's
    build functionality in mind, which at the time of this plugin's inception
    had to be specified in init.lua/init.vim and could not be set on
    a by-project basis."

    This plugin should be combined with the TexLab LSP server, and it only
    works on neovim.

* [LaTeX-Box](https://github.com/LaTeX-Box-Team/LaTeX-Box)

    VimTeX currently has most of the features of LaTeX-Box, as well as
    some additional ones. See [here](#features) for a relatively complete list
    of features.

    One particular feature that LaTeX-Box has but VimTeX misses, is the ability
    to do single-shot compilation _with callback_. This functionality was
    removed because it adds a lot of complexity for relatively little gain
    (IMHO).

* [AutomaticTexPlugin](http://atp-vim.sourceforge.net)
* [vim-latex-live-preview](https://github.com/xuhdev/vim-latex-live-preview)

For more alternatives and more information and discussions regarding LaTeX
plugins for Vim, see:

* [What are the differences between LaTeX plugins](http://vi.stackexchange.com/questions/2047/what-are-the-differences-between-latex-plugins)
* [List of LaTeX editors (not only Vim)](https://tex.stackexchange.com/questions/339/latex-editors-ides)
