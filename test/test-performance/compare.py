"""Compare against upstream VimTeX or an earlier Lua checkout.

The 'upstream' column always identifies the positional reference checkout.
"""

import argparse
import json
import os
import shutil
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent


def startup(runtime, main, env):
    # On Linux Python's monotonic clock and uv.hrtime() both use CLOCK_MONOTONIC.
    # Record the timestamp inside Neovim so shutdown is outside the interval.
    env["BENCH_RTP"] = str(runtime)
    setup = (
        "lua vim.opt.rtp:prepend(vim.env.BENCH_RTP); "
        "vim.opt.rtp:append(vim.env.BENCH_RTP..'/after')"
    )
    finish = (
        "lua vim.cmd('redraw!'); local t = vim.uv.hrtime(); "
        "assert(vim.b.current_syntax == 'tex' and vim.fn.exists(':VimtexInfo') == 2); "
        "assert(vim.bo.indentexpr:lower():find('vimtex') and vim.fn.screenchar(1,1)>0); "
        "io.write(string.format('%.0f', t))"
    )
    cmd = [
        "nvim",
        "--clean",
        "--headless",
        "-n",
        "-i",
        "NONE",
        "--cmd",
        setup,
        main,
        "-c",
        finish,
        "-c",
        "qa!",
    ]
    start = time.monotonic_ns()
    proc = subprocess.run(
        cmd, cwd=main.parent, env=env, capture_output=True, check=True, timeout=120
    )
    if not proc.stdout.isdigit():
        raise RuntimeError(proc.stderr.decode(errors="replace")[-1800:])
    ms = (int(proc.stdout) - start) / 1e6
    assert ms > 0
    return {"metrics": {"startup": ms}, "counts": {}}


def measure(runtime, mode, main, extra, folder):
    folder.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    for key in ("CACHE", "CONFIG", "DATA", "STATE"):
        env[f"XDG_{key}_HOME"] = str(folder / key)
    if mode == "startup":
        return startup(runtime, main, env)
    out = folder / "result"
    cmd = [
        "nvim",
        "--clean",
        "--headless",
        "-n",
        "-i",
        "NONE",
        "-l",
        HERE / "compare.lua",
        runtime,
        mode,
        main,
        out,
    ]
    if extra:
        cmd.append(extra)
    out.unlink(missing_ok=True)
    proc = subprocess.run(
        cmd, check=False, cwd=main.parent, env=env, capture_output=True, timeout=120
    )
    if proc.returncode or not out.exists():
        raise RuntimeError(proc.stderr.decode(errors="replace")[-1800:])
    return json.loads(out.read_text())


def compare(folder, rows):
    """Keep only counts in the report. Delete all document data after the run."""
    checks = {}
    assert rows["lua"]["counts"].keys() == rows["upstream"]["counts"].keys()
    for label in rows["lua"]["counts"]:
        a, b = [
            (folder / name / ("result." + label)).read_bytes().splitlines()
            for name in ("lua", "upstream")
        ]
        assert len(a) == rows["lua"]["counts"][label]
        assert len(b) == rows["upstream"]["counts"][label]
        diff = sum(x != y for x, y in zip(a, b)) + abs(len(a) - len(b))
        info = {"lua": len(a), "upstream": len(b), "different_rows": diff}
        if diff:
            x, y = Counter(a), Counter(b)
            info.update(
                lua_only=sum((x - y).values()), upstream_only=sum((y - x).values())
            )
            if label in ("bib", "toc", "source") and len(a) == len(b):
                pairs = [(json.loads(x), json.loads(y)) for x, y in zip(a, b) if x != y]
                info["field_differences"] = [
                    sum(u[i] != v[i] for u, v in pairs) for i in range(len(pairs[0][0]))
                ]
                if label == "bib":
                    info["non_whitespace_rows"] = sum(
                        any(
                            "".join(str(s).split()) != "".join(str(t).split())
                            for s, t in zip(u, v)
                        )
                        for u, v in pairs
                    )
        checks[label] = info
    return checks


def run_pair(args, mode, main, extra, folder, index, reset):
    if reset and folder.exists():
        shutil.rmtree(folder)
    runtimes = {"lua": args.lua, "upstream": args.upstream}
    order = list(runtimes)
    if index % 2:
        order.reverse()
    rows = {
        name: measure(runtimes[name], mode, main, extra, folder / name)
        for name in order
    }
    return {
        "first": order[0],
        "checks": compare(folder, rows),
        **{name: row["metrics"] for name, row in rows.items()},
    }


def report(tag, runs):
    print(tag, "pairs", len(runs), flush=True)
    for label in sorted(runs[0]["lua"]):
        x, y = (median(r[impl][label] for r in runs) for impl in ("lua", "upstream"))
        print(f"  {label:18} {x:11.4f} {y:11.4f}   {y / x if x else 0:7.2f}x")
    for label, first in sorted(runs[0]["checks"].items()):
        checks = [row["checks"][label] for row in runs]
        print(" ", label, first, flush=True)
        if any(c != first for c in checks):
            print(
                "    Checks vary between pairs. See the JSON for each result.",
                flush=True,
            )


def fixtures(root, images):
    def write(name, lines):
        path = root / name
        path.write_text("\n".join(lines) + "\n")
        return path

    pre = [r"\documentclass{article}", r"\begin{document}"]
    end = [r"\end{document}"]
    main = write("main.tex", pre + ["Plain text with {a pair} and $a+b=c$."] + end)
    prose = write(
        "prose.tex",
        pre
        + [
            line
            for i in range(200)
            for line in (
                rf"\section{{Section {i}}}",
                r"\begin{quote}",
                r"A paragraph with \emph{emphasis} and $a+b=c$.",
                "Another line of text.",
                r"\end{quote}",
            )
        ]
        + end,
    )
    verb = write(
        "verb.tex",
        pre
        + [r"\begin{verbatim}"]
        + [f"  code  {i}" for i in range(160)]
        + [r"\end{verbatim}"]
        + end,
    )
    log = write(
        "main.log",
        [
            line
            for i in range(1, 501)
            for line in (
                f"{main}:{i}: Undefined control sequence.",
                f"l.{i} \\undefined",
            )
        ],
    )
    if images:
        for i in range(100):
            folder = root / "images" / f"sub{i}"
            folder.mkdir(parents=True)
            (folder / "image.png").touch()
    return {
        "prose": ("indent", prose, None),
        "verbatim": ("indent", verb, None),
        "editing": ("editing", main, None),
        "images": ("images", main, None),
        "log": ("log", main, log),
    }


def generate_bib(path, entries):
    with path.open("w") as stream:
        for i in range(entries):
            stream.write(
                f"@article{{paper{i:06d},\n"
                f"  author = {{Doe, Jane and Writer, Alex}},\n"
                f"  title = {{Sample document {i} with a unique title}},\n"
                "  journal = {Journal of Examples},\n"
                f"  year = {{{1980 + i % 45}}},\n"
                f"  volume = {{{1 + i % 100}}},\n"
                "  pages = {10--25}\n}\n"
            )


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("upstream", type=Path)
    p.add_argument("--lua", type=Path, default=HERE.parents[1])
    p.add_argument("--main", type=Path)
    p.add_argument("--chapter", type=Path)
    bib = p.add_mutually_exclusive_group()
    bib.add_argument("--bib", type=Path)
    bib.add_argument("--entries", type=int, help="Generate this many BibTeX records")
    p.add_argument("--workdir", type=Path, help="Parent directory for generated inputs")
    p.add_argument("--only", nargs="+")
    p.add_argument("--pairs", type=int, default=5)
    p.add_argument("--cold", type=int, default=0, help="Additional empty-cache pairs")
    p.add_argument("--out", type=Path, required=True)
    args = p.parse_args()
    if args.pairs < 0 or args.cold < 0 or not args.pairs + args.cold:
        p.error("Specify nonnegative pair counts and at least one measured pair")
    if args.entries is not None and args.entries < 1:
        p.error("--entries must be positive")
    args.lua, args.upstream = args.lua.resolve(), args.upstream.resolve()
    assert (args.lua / "plugin/vimtex.lua").exists()
    if not any(
        (args.upstream / f"plugin/vimtex.{ext}").is_file() for ext in ("vim", "lua")
    ):
        p.error("The reference checkout must contain a VimTeX plugin")
    with (
        tempfile.TemporaryDirectory() as scratch,
        tempfile.TemporaryDirectory(dir=args.workdir) as inputs,
    ):
        tmp = Path(scratch)
        root = Path(inputs).resolve()
        cases = fixtures(root, not args.only or "images" in args.only)
        project = (args.main or HERE.parent / "test-toc-speed/main.tex").resolve()
        for mode in ("startup", "project", "toc", "completion", "omni"):
            cases[mode] = (mode, project, None)
        if args.chapter:
            cases["indent"] = ("indent", project, args.chapter.resolve())
            cases["chapter"] = ("chapter", project, args.chapter.resolve())
        thesis = HERE.parent / "test-indentation-timing/thesis.tex"
        cases["thesis"] = ("indent", thesis, None)
        cases["scroll"] = ("scroll", thesis, None)
        if not args.only or {"bib", "cite_omni"}.intersection(args.only):
            library = root / "references.bib"
            if args.entries:
                generate_bib(library, args.entries)
            else:
                shutil.copy2(args.bib or HERE.parent / "common/huge.bib", library)
            shutil.copy2(library, root / "isolated.bib")
            paper = root / "bib.tex"
            paper.write_text(
                "\\documentclass{article}\n\\bibliography{references}\n"
                "\\begin{document}\nPaper\n\\end{document}\n"
            )
            cases["bib"] = ("bib", paper, root / "isolated.bib")
            cases["cite_omni"] = ("cite_omni", paper, None)
        results = {}
        if args.only and not set(args.only) <= cases.keys():
            p.error("Available cases with these inputs: " + ", ".join(sorted(cases)))
        for case in args.only or cases:
            mode, file, extra = cases[case]
            cache = tmp / case
            for phase, count in (("cold", args.cold), ("warm", args.pairs)):
                if not count:
                    continue
                key = case + "_" + phase
                if phase == "warm" and not args.cold:
                    run_pair(args, mode, file, extra, cache, 1, True)
                results[key] = []
                for i in range(count):
                    row = run_pair(args, mode, file, extra, cache, i, phase == "cold")
                    results[key].append(row)
                    args.out.write_text(json.dumps(results, indent=2) + "\n")
                report(key, results[key])


if __name__ == "__main__":
    main()
