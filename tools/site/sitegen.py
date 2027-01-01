#!/usr/bin/env python3
"""Generate the Hugo content of the project site from the repository.

    python3 -I tools/site/sitegen.py --root . --out DIR

writes DIR/content (Markdown pages for Hugo, theme Hextra, with the site-kit
module) and DIR/static (llms.txt, llms-full.txt, the raw data). Nothing is
written inside the repository: every page is derived from results/, docs/
and CITATION.cff on each build, so the site cannot drift from the results
files, and two builds of one commit are identical (no build time is
written). The pages follow the site-kit SPEC pinned in site/go.mod
(site-kit.json at the repository root). See tools/site/build.sh.
"""
import argparse
import copy
import csv
import datetime
import html
import math
import os
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile
from collections import Counter

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import latexify  # noqa: E402
import xlsx  # noqa: E402
import ods  # noqa: E402

csv.field_size_limit(1 << 30)   # a Gröbner basis in the result column exceeds the default 128 KiB field

REPO = "https://github.com/casbench/casbench.github.io"
DEFAULT_SITE = "https://casbench.github.io/"
BLOB = REPO + "/blob/main"
PAPER = "JuliaCon Proceedings paper on Giac.jl (in preparation, 2027)"

# bench key -> (title, one-line description)
BENCHES = {
    "A_ffi": ("A. FFI overhead", "Microseconds per call through each dispatch level of Giac.jl, minimum over rounds."),
    "A_interfaces": ("A. Interface paths", "Expansion through prebuilt objects, text, and persistent or newly started processes."),
    "B_cas": ("B. CAS operations", "expand, factor, integrate and simplify on fixed inputs, checked by the harness."),
    "C_ifactor": ("C. Integer factorisation", "Giac.ifactor, Primes.factor and LibPARI on Int64 values, smooth integers and semiprimes of 20 to 60 digits."),
    "D_coverage": ("D. Functional coverage", "One problem per capability: is the operation available, and is the answer right?"),
    "E_suite": ("E. Problem suite", "A problem suite written for this repository, in twelve categories from antiderivatives to number theory, transforms and a model-to-Jacobian pipeline."),
    "F_integration": ("F. Integration sample", "A stratified sample of the 12000.org independent integration tests, checked by differentiation."),
    "G_groebner": ("G. Gröbner bases", "Reduced Gröbner bases of classical systems (katsura, cyclic, eco, noon) over Q and a prime field."),
    "H_osr": ("H. OSR rules", "The integration rules of OpenSymbolicRules v1 as problems: every integrand, checked by differentiation and against the Lean-certified replacement."),
    "I_scale": ("I. Throughput at scale", "How the time grows with the size of the expression: dense expansion, a large derivative, a series, substitution, evaluation and code generation on random trees of up to a hundred thousand leaves."),
    "J_rur": ("J. Rational univariate representations", "Polynomial system solving over Q, with high-precision real and complex substitution and checks of the lifting map."),
}
OSR = "https://opensymbolicrules.github.io/"
# third-party material (site-kit SPEC section 3): (source, licence, how it is used)
SOURCES = [
    ("The 12000.org independent integration tests (Nasser M. Abbasi, Summer 2024 edition)",
     "no licence stated; their problems come from the Rubi test suite (MIT) and the collections it cites",
     "bench F quotes 639 of their entries, with the file and line of each, translated to each system's syntax."),
    ("The classical polynomial systems of the literature (Katsura, cyclic-n, eco, noon, Henrion, Chandrasekhar)",
     "mathematical definitions; no code or collection copied",
     "benches G and J; tools/groebner/systems.jl writes them from their definitions."),
    ("[GrobX](https://github.com/code1-de/grobx)", "GPL-3.0-only",
     "compared Gröbner engine; historical results used 0.73.3. The current Linux wheel and its hash are pinned in flake.nix; no external problem collection copied."),
    (f"[OpenSymbolicRules]({OSR}) v1 integration rules", "MIT",
     "bench H is derived from them: every rule's integrand and conditions, its Lean verdict and certified antiderivative, "
     "pinned as the git submodule osr/Integration (also written by the author: see Disclosures)."),
    ("B. Parisse, external review of this benchmark, 2026-11-21", "review; no external problem collection copied",
     "the radical difference and the zero-recognition formulation in bench E."),
    ("[B. C. Berndt, Ramanujan's Notebooks, Part IV, Chapter 23](https://link.springer.com/book/10.1007/978-1-4612-0879-2)",
     "reference only; no text or collection copied", "classical context for radical identities and near-integers; the added simple radicals are checked algebraically."),
    ("[B. Green, The Ramanujan constant](https://people.maths.ox.ac.uk/greenbj/papers/ramanujanconstant.pdf)",
     "reference only; no text or collection copied", "the near-integer control in bench E; its interval is computed independently with directed MPFR rounding."),
    ("SymJ.jl's bench/cas comparison", "MIT", "the structure of the adapters and of the supervisor follows it."),
]
NOT_REPRODUCED = ("Third-party 12000.org scores from the Summer 2024 edition are not rerun here. Systems not run: Reduce (not in nixpkgs), Rubi (it needs "
                  "Mathematica), Mathematica and Maple (proprietary); Singular.jl does not precompile on Julia 1.13 at the "
                  "pinned versions, so Singular runs through SageMath.")
STATUSES = ("verified", "verified_numeric", "verified_nonelementary", "wrong", "unverified", "unsolved", "unavailable", "error", "timeout")
STATUS_HELP = {
    "verified": "historical check passed, or an exact or symbolic check passed",
    "verified_numeric": "answer passed its numeric check",
    "verified_nonelementary": "the system states that there is no elementary antiderivative, and that is right (benches F and H)",
    "wrong": "returned, and the check failed",
    "unverified": "returned, but the check could not evaluate it",
    "unsolved": "returned unevaluated or incomplete, or the system declared that it cannot",
    "unavailable": "no operation of that kind in the system, as wired in its adapter",
    "error": "the call raised, or the worker crashed",
    "timeout": "over the per-case limit",
    "verified_symbolic": "the system simplified the derivative residual to zero",
    "verify_timeout": "the separate symbolic verification exceeded its budget",
    "verify_unsolved": "the separate symbolic verification did not establish zero",
}
FIXED_KEYS = {"host", "kernel", "cpu", "memory_GiB", "julia", "julia_threads", "bench"}
# the supervisor records a timeout or a crash under the system key, not the label
SYSTEM_LABELS = {"giac": "Giac.jl", "symbolics": "Symbolics.jl", "sympy": "SymPy", "bela": "Bela", "symj": "SymJ.jl",
                 "primes": "Primes.jl factor", "pari": "LibPARI.jl factors", "groebner": "Groebner.jl",
                 "msolve": "msolve (AlgebraicSolving.jl)", "maxima": "Maxima", "fricas": "FriCAS",
                 "sage_giac": "Sage/Giac", "sage_maxima": "Sage/Maxima", "sage_fricas": "Sage/FriCAS", "sage_sympy": "Sage/SymPy",
                 "sage_singular": "Sage/Singular", "macaulay2": "Macaulay2", "grobx": "GrobX", "symengine": "SymEngine.jl", "computeengine": "Compute Engine",
                 "rssn": "RSSN", "mathilda": "mathilda"}


def package(label):
    """(kind, name) of what a system column measures: the Julia package (the first word, when it ends in .jl:
    "Primes.jl factor" is Primes.jl) or the other system ("msolve (AlgebraicSolving.jl)" is msolve, every
    Sage/<engine> column is SageMath driving that engine)."""
    w = label.split()[0]
    if w.endswith(".jl"):
        return ("julia", w)
    if label.startswith("Sage/"):
        return ("external", "SageMath")
    return ("external", label.split(" (")[0].strip())




def read_system_links(path):
    """Rows of docs/systems.tsv: where each system of the results lives (system, project, role, homepage, source)."""
    if not path.exists():
        return []
    with open(path, newline="", encoding="utf-8") as f:
        lines = [l for l in f if not l.startswith("#")]
    return [{k: (v or "").strip() for k, v in r.items()} for r in csv.DictReader(lines, delimiter="\t", quoting=csv.QUOTE_NONE)
            if r.get("system") and r.get("project")]


def read_planned(path):
    """Rows of docs/planned.tsv: systems planned and not yet measured (system, version, benches, adapter, status, link)."""
    if not path.exists():
        return []
    with open(path, newline="", encoding="utf-8") as f:
        lines = [l for l in f if not l.startswith("#")]
    return [{k: (v or "").strip() for k, v in r.items()} for r in csv.DictReader(lines, delimiter="\t", quoting=csv.QUOTE_NONE)
            if r.get("system")]


def url_text(u):
    """A link's visible text: the address without its scheme and trailing slash."""
    return re.sub(r"^https?://", "", u).rstrip("/")


def read_disclosures(path):
    """Rows of docs/disclosures.tsv, the conflict of interest declarations of the contributors
    (contributor, orcid, project, kind, role, note); every contributor writes their own rows."""
    rows = []
    if not path.exists():
        return rows
    with open(path, newline="", encoding="utf-8") as f:
        lines = [l for l in f if not l.startswith("#")]
    for r in csv.DictReader(lines, delimiter="\t", quoting=csv.QUOTE_NONE):
        if r.get("contributor") and r.get("project"):
            rows.append({k: (v or "").strip() for k, v in r.items()})
    return rows
DISCLAIMER = ("These benchmarks are an individual, non-commercial project. They are not produced, endorsed or certified by "
              "the authors of the systems they compare or of the problem collections they use. Their aim is dated, reproducible "
              "and checkable numbers, and better systems through the failures they show. The numbers were measured on the "
              "machines and with the versions recorded in the results files, and the systems move quickly: a status is a "
              "claim to check against the results files, not a verdict on a system, and an unsolved or wrong case may hide an "
              "error of the benchmark itself, a command generated wrongly for that system, which is why every case page shows "
              "the exact input sent next to the output. Corrections are welcome.")
PROVENANCE = ("An AI assistant wrote the harness, the adapters, the task files of benches B, D, E and F to I, the checks, the "
              "site generator and the documentation, and ran the benches on the measuring machine. The problems of benches F, G "
              "and H come from third parties "
              "(Sources, below). Earlier changes were reviewed by the author; the current reorientation awaits contributor review. The statuses and times are produced by the scripts, "
              "not by the assistant. A person decides what is reported upstream.")
# status word -> site-kit tone (SPEC 0.4, section 5): one tone per word across the site
BADGE_TONES = {"verified": "good", "verified_numeric": "good", "verified_nonelementary": "good", "wrong": "bad", "unverified": "info", "unsolved": "alt-dashed",
               "unavailable": "neutral-dashed", "error": "warn-dashed", "timeout": "warn",
               "verified_symbolic": "good", "verify_timeout": "warn", "verify_unsolved": "alt-dashed"}

WORKFLOW = """
Every bench follows the same path from fixed inputs to the pages of this site. The diagrams are the
contract of the repository: a number that is not produced this way is not reported.

### From inputs to results

```mermaid
flowchart LR
    I["fixed inputs: problems.jl, inputs.jl, tasks_SYSTEM.jl"] --> S
    S["lib/supervise.jl: one Julia process per bench and system, time and memory limits, restart after a crash"] --> W
    W["lib/worker.jl: loads the adapter and the problem file"] --> A
    A["lib/adapters/SYSTEM.jl: OPS, EVAL, UNSOLVED, VERSIONS"] --> C
    C{"check in plain Julia, system-neutral"} -->|verified, wrong, unverified| R
    W --> V["optional integration self-check in a separate supervised process"]
    V --> R
    A -->|missing operation| U[unavailable] --> R
    A -->|declined or unevaluated| N[unsolved] --> R
    S -->|time or memory limit, signal| T[timeout or error] --> R
    R[("results/HOST/BENCH_SYSTEM.tsv with machine.txt and environment.txt")]
```

### From results to tables, figures and pages

```mermaid
flowchart LR
    R[("results/REFERENCE-HOST/*.tsv")] --> M["make_tables.jl"]
    M --> T["tables/*.tex"] & F["figures/E_times.tex"] & S["results/summary.md and history.tsv"]
    R --> G["tools/site/sitegen.py"] --> H["Hugo, Hextra and site-kit"] --> P["this site"]
    T & F -->|copied, submodule bumped| J["the paper repository"]
    CI["CI: make_tables.jl on the committed results must reproduce tables, figures and summary"] -.-> T
```

### How a status is decided

```mermaid
flowchart TD
    Q[call the operation] --> X{raised?}
    X -->|declares it cannot| UN[unsolved]
    X -->|other exception| ER[error]
    X -->|no| O{answer}
    O -->|nothing, empty, unevaluated form| UN
    O -->|expression| K{system-neutral check}
    K -->|passes| V[verified]
    K -->|fails| WR[wrong]
    K -->|cannot evaluate| UV[unverified]
    Q -.->|over the time limit| TO[timeout]
```

### Reproducing

```mermaid
sequenceDiagram
    participant U as you
    participant N as nix run (the bench app)
    participant J as julia (one process per bench and system)
    U->>N: git clone with submodules, then nix run the bench app of the flake
    N->>N: pin julia, python with sympy and the other systems, record environment.txt
    N->>J: lib/supervise.jl for every bench and system
    J-->>N: results/HOST/BENCH_SYSTEM.tsv
    N->>N: make_tables.jl
    N-->>U: tables, figures, results/summary.md
```
"""


def esc(s):
    return html.escape(str(s), quote=False)


# keys of a machine.txt block that describe the run, not a version of what it measured
RUN_KEYS = FIXED_KEYS | {"run_id", "harness_commit", "harness_dirty", "giac_jl_commit", "osr_commit", "host_slug",
                         "load_avg", "calibration_s", "system"}
VERSION_NAMES = {"giac_version": "GIAC"}


def clean_version(value):
    """The version number in a recorded value: the tools print banners, store paths and release dates around it
    (`SageMath version 10.9, Release Date: …`, FriCAS's `…-fricas-1.4.0/…`); "" when there is none."""
    m = re.search(r"\d+(?:\.\d+)+(?:\+\d+)?", value)
    return m.group(0) if m else ""


def version_item(name, value):
    """"name version", the value reduced to its version number (`sage_algorithm` names a backend, kept as is)."""
    if name == "sage_algorithm":
        return f"{name} {value}"
    version = clean_version(value)
    return f"{VERSION_NAMES.get(name, name)} {version}" if version else f"{VERSION_NAMES.get(name, name)} (version not recorded)"


def machine_versions(kv):
    """The versions of a machine.txt block, "name version; …" in name order (paths of executables left out)."""
    items = [version_item(k, v.strip('"')) for k, v in kv.items() if k not in RUN_KEYS and "executable" not in k]
    return "; ".join(sorted(items, key=str.casefold))


# how run_all.jl drives a bench: the environment variable of its per-case limit and its default (s); the limit a
# run used is not recorded
TIMEOUTS = {"A_interfaces": ("BENCH_TIMEOUT_A_INTERFACES", 120), "B_cas": ("BENCH_TIMEOUT_B", 120),
            "C_ifactor": ("BENCH_TIMEOUT_C", 600), "D_coverage": ("BENCH_TIMEOUT_D", 120), "E_suite": ("BENCH_TIMEOUT_E", 60),
            "F_integration": ("BENCH_TIMEOUT_F", 30), "G_groebner": ("BENCH_TIMEOUT_G", 300), "H_osr": ("BENCH_TIMEOUT_H", 30),
            "I_scale": ("BENCH_TIMEOUT_I", 300), "J_rur": ("BENCH_TIMEOUT_G", 300)}
SUBPROCESS_SYSTEMS = {"maxima", "fricas", "sage_giac", "sage_maxima", "sage_fricas", "sage_sympy", "sage_singular",
                      "macaulay2", "grobx", "computeengine", "mathilda"}
# a system that runs from the Julia environment of another one
ENVIRONMENTS = {"bela": "sympy"}
SYSTEM_KEYS = {v: k for k, v in SYSTEM_LABELS.items()}


def rerun_command(bench, system, idx):
    """The shell command that reruns one case of a bench for a system, as run_all.jl drives it, or None."""
    key = SYSTEM_KEYS.get(system)
    if bench == "A_ffi":
        return "julia --startup-file=no -t 1 --project=envs/giac A_ffi/run.jl out.tsv   # the whole bench A"
    if key is None:
        return None
    if bench == "C_ifactor":
        return (f"BENCH_STOP={idx} julia --startup-file=no -t 1 --project=envs/intfactor C_ifactor/worker.jl "
                f"C_ifactor {key} out.tsv {idx} progress")
    env = "subprocess" if key in SUBPROCESS_SYSTEMS else ENVIRONMENTS.get(key, key)
    return f"BENCH_STOP={idx} julia --startup-file=no -t 1 --project=envs/{env} lib/worker.jl {bench} {key} out.tsv {idx} progress"


def history_versions(text):
    """The `versions` column of results/history.tsv, each item reduced to "name version", in name order."""
    items = []
    for item in (t.strip() for t in text.split(";")):
        if item and "executable" not in item:
            name, _, value = item.partition(" ")
            items.append(version_item(name, value))
    return "; ".join(sorted(items, key=str.casefold))


def history_label(key):
    """The label of a history row's system key: `hard_giac` (the hard tier of bench G, its own row) is "Giac.jl (hard tier)"."""
    if key.startswith("hard_"):
        base = key[len("hard_"):]
        return SYSTEM_LABELS.get(base, base) + " (hard tier)"
    return SYSTEM_LABELS.get(key, key)


def system_slug(label):
    """Directory name of a system page: "Giac.jl" is giac-jl, "Sage/Giac" sage-giac."""
    return re.sub(r"[^a-z0-9]+", "-", label.lower()).strip("-")


def system_anchor(label):
    """Anchor of a system's answer on a case page: every table cell of a bench links to it."""
    return "sys-" + system_slug(label)


def slug(idx, name):
    """Directory name of a case page: index and a short ASCII form of the case name."""
    t = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:48].rstrip("-")
    return f"{idx:03d}-{t}" if t else f"{idx:03d}"


def badge(status):
    """A status word in the site-kit badge markup: its tone from BADGE_TONES, the word always shown."""
    tone = BADGE_TONES.get(status, "neutral")
    return (f'<span class="sk-badge sk-tone--{tone}" data-status="{esc(status)}" '
            f'title="{esc(STATUS_HELP.get(status, status))}">{esc(status)}</span>')


def fmt_time(s):
    if s is None or isinstance(s, float) and math.isnan(s):
        return ""
    if s < 1e-3:
        return f"{s * 1e6:.0f} µs"
    if s < 1:
        return f"{s * 1e3:.1f} ms"
    return f"{s:.2f} s"


def front(title, weight=None, yaml="", **extra):
    """YAML front matter: title, weight, the extra keys (Python reprs of strings and lists), then raw YAML lines."""
    lines = ["---", f"title: {title!r}"]
    if weight is not None:
        lines.append(f"weight: {weight}")
    for k, v in extra.items():
        lines.append(f"{k}: {v!r}")
    if yaml:
        lines.append(yaml.rstrip("\n"))
    lines.append("---")
    return "\n".join(lines) + "\n\n"


def read_tsv(path):
    rows = []
    with open(path, newline="", encoding="utf-8") as f:
        for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            full_text = "verify_input" in r
            r.setdefault("input", "")
            r.setdefault("verify_status", "")
            r.setdefault("verify_input", "")
            # Backslash escapes in the TSV preserve newlines and tabs without
            # flattening the command or corrupting Unicode.
            escapes = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\"}
            decode = lambda value: re.sub(r"\\([nrt\\])", lambda m: escapes[m.group(1)], value or "")
            r["verify_input"] = decode(r["verify_input"])
            if full_text:
                r["input"] = decode(r["input"])
                r["result"] = decode(r.get("result", ""))
                r["note"] = decode(r.get("note", ""))
            try:
                r["verify_time_s"] = float(r.get("verify_time_s") or "nan")
            except ValueError:
                r["verify_time_s"] = math.nan
            try:
                r["idx"] = int(r["idx"])
                r["t_first_s"] = float(r["t_first_s"])
                r["t_warm_s"] = float(r["t_warm_s"])
            except (KeyError, ValueError):
                continue
            rows.append(r)
    return rows


def etime(r):
    return r["t_warm_s"] if math.isfinite(r["t_warm_s"]) else r["t_first_s"]


SOLVED_STATUSES = {"verified", "verified_numeric", "verified_symbolic", "verified_nonelementary"}
TIMED_STATUSES = SOLVED_STATUSES | {"wrong", "unverified", "unsolved"}   # the statuses a table shows a time for
# the badge tones as spreadsheet colours (font, fill), for the conditional formats of the XLSX tables
TONE_FILLS = {"good": ("065F46", "D1FAE5"), "bad": ("991B1B", "FEE2E2"), "info": ("1E40AF", "DBEAFE"),
              "alt-dashed": ("5B21B6", "EDE9FE"), "neutral-dashed": ("475569", "F1F5F9"),
              "warn-dashed": ("9A3412", "FFEDD5"), "warn": ("92400E", "FEF3C7")}


def operation_metrics(rows):
    """Statistics for one operation; failures count as attempted, never as times."""
    attempted = [r for r in rows if r["status"] != "unavailable"]
    solved = [r for r in attempted if r["status"] in SOLVED_STATUSES]
    times = sorted(etime(r) for r in solved if math.isfinite(etime(r)) and etime(r) >= 0)
    n, k = len(attempted), len(solved)
    if not n or 2 * k < n or len(times) != k:
        return n, k, None
    def q(p):
        x = (len(times) - 1) * p
        lo, hi = math.floor(x), math.ceil(x)
        return times[lo] + (times[hi] - times[lo]) * (x - lo)
    return n, k, (q(.25), q(.5), q(.75))


def self_verification_summary(rows):
    solved = [r for r in rows if r["status"] in SOLVED_STATUSES]
    measured = [r for r in solved if r.get("verify_status") in {"verified_symbolic", "verify_timeout", "verify_unsolved"}]
    if not measured:
        return "not measured"
    passed = [r for r in measured if r["verify_status"] == "verified_symbolic"]
    times = sorted(r.get("verify_time_s", math.nan) for r in passed if math.isfinite(r.get("verify_time_s", math.nan)))
    result = f"{len(passed)}/{len(solved)}; {len(measured)} checked"
    if times and len(times) == len(passed) and 2 * len(passed) >= len(solved):
        def q(p):
            x = (len(times) - 1) * p
            lo, hi = math.floor(x), math.ceil(x)
            return times[lo] + (times[hi] - times[lo]) * (x - lo)
        result += f"; median {fmt_time(q(.5))} [{fmt_time(q(.25))}, {fmt_time(q(.75))}]"
    else:
        result += "; median omitted (fewer than half verified or missing time)"
    return result


def fence(text):
    """A text code block that cannot be broken by backticks in the content."""
    longest = max((len(m.group()) for m in re.finditer(r"`+", text)), default=0)
    marker = "`" * max(3, longest + 1)
    return marker + "text\n" + text + "\n" + marker + "\n"


# colours of the dot plot of the bench pages (one per system); the history charts use site-kit's validated pair
PALETTE = ["#1f77b4", "#d62728", "#2ca02c", "#9467bd", "#ff7f0e", "#8c564b", "#e377c2", "#17becf", "#7f7f7f", "#bcbd22"]


def tnum(d):
    """Seconds since the epoch of an ISO date string, 0 when it does not parse."""
    try:
        return datetime.datetime.fromisoformat(d.replace(" ", "T")).timestamp()
    except ValueError:
        return 0.0


def read_history(path):
    """Rows of results/history.tsv (dates as ISO strings, numbers parsed)."""
    rows = []
    if not path.exists():
        return rows
    with open(path, newline="", encoding="utf-8") as f:
        for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            try:
                r.setdefault("host", "")
                for k in ("n", "verified", "wrong", "unverified", "unsolved", "unavailable", "error", "timeout"):
                    r[k] = int(r[k])
                r["t_warm_median"] = float(r["t_warm_median"])
                r["t_warm_sum"] = float(r["t_warm_sum"])
            except (KeyError, ValueError):
                continue
            rows.append(r)
    rows.sort(key=lambda r: r["date"])
    return rows


def viz_chart(series, title, ylabel, log=False):
    """History charts in the site-kit markup (SPEC 0.4, sections 7 and 11): series = {label: [(date, value), ...]}.

    Time on the x axis, one y axis starting at 0 (or logarithmic, base 10, named in the axis label). A chart has
    at most two series, in site-kit's two validated colours; beyond that the series become small multiples on one
    scale. Each chart is svg.viz-chart with an aria-label, one tab stop (data-viz="dense": the arrow keys step
    through the dates, site-kit's viz.js shows every series at a date), and its points are g.viz-pt whose
    aria-label starts with their date. The table of the values is on the page (the runs table)."""
    clean = {}
    for lab, ps in series.items():
        ps = sorted(((d, v) for d, v in ps if v == v and (not log or v > 0)), key=lambda q: tnum(q[0]))
        if ps:
            clean[lab] = ps
    if not clean:
        return f"<p><em>{esc(title)}: no data yet.</em></p>\n"
    pts = [(d, v) for ps in clean.values() for d, v in ps]
    xs = [tnum(d) for d, _ in pts]
    x0, x1 = min(xs), max(xs)
    if x1 <= x0:
        x0, x1 = x0 - 43200, x1 + 43200
    if log:
        lv = [math.log10(v) for _, v in pts]
        y0, y1 = math.floor(min(lv)), math.ceil(max(lv))
        y1 = y1 if y1 > y0 else y0 + 1
    else:
        y0, y1 = 0.0, max(1.0, max(v for _, v in pts) * 1.1)
    dates = sorted({d for d, _ in pts}, key=tnum)

    def panel(items, label, width, height):
        ml, mr, mt, mb = 56, 14, 12, 40
        pw, ph = width - ml - mr, height - mt - mb
        X = lambda t: ml + (t - x0) / (x1 - x0) * pw
        Y = lambda v: mt + ph - ((math.log10(v) if log else v) - y0) / (y1 - y0) * ph
        out = [f'<svg class="viz-chart" viewBox="0 0 {width} {height}" aria-label="{esc(label)}" tabindex="0" data-viz="dense">']
        n = (y1 - y0) if log and (y1 - y0) <= 6 else 4
        for k in range(int(n) + 1):                           # grid from the bottom up (viz.js reads the first and last)
            v = y0 + (y1 - y0) * k / n
            y = mt + ph - ph * k / n
            tick = f"{10 ** v:.3g}" if log else f"{v:.0f}"
            out.append(f'<line class="viz-grid" x1="{ml}" y1="{y:.1f}" x2="{ml + pw}" y2="{y:.1f}"/>'
                       f'<text class="viz-tick" x="{ml - 6}" y="{y + 4:.1f}" text-anchor="end">{tick}</text>')
        out.append(f'<line class="viz-axis" x1="{ml}" y1="{mt + ph}" x2="{ml + pw}" y2="{mt + ph}"/>')
        out.append(f'<text class="viz-label" x="12" y="{mt + ph / 2:.0f}" transform="rotate(-90 12 {mt + ph / 2:.0f})" '
                   f'text-anchor="middle">{esc(ylabel)}{" (log10)" if log else ""}</text>')
        step = max(1, len(dates) // 4)
        for d in dates[::step] + ([dates[-1]] if dates[-1] not in dates[::step] else []):
            out.append(f'<text class="viz-tick" x="{X(tnum(d)):.1f}" y="{mt + ph + 16}" text-anchor="middle">{esc(d[:10])}</text>')
        for c, (lab, ps) in enumerate(items, 1):
            path = " ".join(f"{'M' if j == 0 else 'L'}{X(tnum(d)):.1f},{Y(v):.1f}" for j, (d, v) in enumerate(ps))
            out.append(f'<path class="viz-line" d="{path}" style="stroke:var(--viz-{c})"/>')
            for d, v in ps:
                out.append(f'<g class="viz-pt" aria-label="{esc(d[:16])}: {esc(lab)} {v:.4g}">'
                           f'<circle class="viz-dot" cx="{X(tnum(d)):.1f}" cy="{Y(v):.1f}" r="4" style="fill:var(--viz-{c})"/></g>')
        out.append("</svg>")
        return "\n".join(out)

    if len(clean) <= 2:
        legend = " · ".join(f'<span style="color:var(--viz-{c})">●</span> {esc(lab)}' for c, lab in enumerate(clean, 1))
        return (f'<figure class="viz"><figcaption>{esc(title)}</figcaption>\n{panel(list(clean.items()), title, 720, 240)}\n'
                f"<p>{legend}</p></figure>\n")
    out = [f'<p><strong>{esc(title)}</strong>, one panel per series on one scale:</p>', '<div class="viz-multiples">']
    for lab, ps in clean.items():
        out.append(f'<figure class="viz viz-panel"><figcaption>{esc(lab)}</figcaption>\n{panel([(lab, ps)], f"{title}: {lab}", 360, 170)}</figure>')
    out.append("</div>")
    return "\n".join(out) + "\n"


STATUS_COLORS = {
    "verified": "#176b4d", "verified_numeric": "#237c8f", "verified_symbolic": "#315aab",
    "verified_nonelementary": "#4b7f52",
    "wrong": "#a72c31", "unverified": "#7353a3", "unsolved": "#9a5b06",
    "unavailable": "#68717e", "error": "#a23f73", "timeout": "#76502d",
}


def status_chart(systems, label="system", links=None):
    """Plot recorded answer statuses, including unavailable and any unknown status."""
    return status_count_chart({name: Counter(r["status"] for r in rows) for name, rows in systems.items()}, label, links)


HISTORY_STATUSES = ("verified", "wrong", "unverified", "unsolved", "unavailable", "error", "timeout")


def status_history_chart(rows, label="run"):
    """Statuses of one series of results/history.tsv (a system on a host, for a bench) through time, oldest first:
    a stacked area chart at a fixed 100% height (one column per run date, x axis = run date, y axis = percent of
    cases), with the counts table below. History rows count every verified kind (exact, numeric, symbolic) as
    verified."""
    rows = sorted(rows, key=lambda r: r["date"])
    n = len(rows)
    dates = [r["date"][:10] for r in rows]
    statuses = [s for s in HISTORY_STATUSES if any(r.get(s) for r in rows)]
    width, left, top, plot_w, plot_h = 900, 46, 26, 820, 170
    step = plot_w / (n - 1) if n > 1 else 0
    xs = [left + i * step for i in range(n)] if n > 1 else [left + plot_w / 2]
    height = top + plot_h + 30
    y = lambda pct: top + plot_h * (1 - pct / 100)
    out = ['<div class="operation-chart-scroll"><svg class="operation-chart status-chart" '
           f'viewBox="0 0 {width} {height}" role="img" aria-label="Answer statuses over time, percent of cases, one column per {label}">']
    for pct in (0, 50, 100):
        out.append(f'<line x1="{left}" y1="{y(pct):.1f}" x2="{left + plot_w}" y2="{y(pct):.1f}" stroke="currentColor" opacity=".25"/>')
        out.append(f'<text x="{left - 6}" y="{y(pct) + 4:.1f}" text-anchor="end" font-size="11">{pct}%</text>')
    cum = [0.0] * n
    for status in statuses:
        color = STATUS_COLORS.get(status, "#515a66")
        heights = [100 * (r.get(status) or 0) / max(1, int(r.get("n") or 0)) for r in rows]
        pts = (" ".join(f"{x:.1f},{y(cum[i] + heights[i]):.1f}" for i, x in enumerate(xs)) + " " +
               " ".join(f"{x:.1f},{y(cum[i]):.1f}" for i, x in reversed(list(enumerate(xs)))))
        out.append(f'<polygon points="{pts}" fill="{color}" stroke="{color}"><title>{esc(status)}</title></polygon>')
        for i, x in enumerate(xs):
            if heights[i] >= 7:
                out.append(f'<text x="{x:.1f}" y="{y(cum[i] + heights[i] / 2) + 4:.1f}" text-anchor="middle" font-size="11" '
                           f'style="fill:white">{heights[i]:.0f}</text>')
        cum = [cum[i] + heights[i] for i in range(n)]
    for i, x in enumerate(xs):
        rot = f' transform="rotate(-40 {x:.1f} {top + plot_h + 12})"' if n > 7 else ""
        out.append(f'<text x="{x:.1f}" y="{top + plot_h + 14}" text-anchor="end" font-size="10"{rot}>{esc(dates[i])}</text>')
    out.append('</svg></div>')
    out.append('<div class="status-chart-legend">' + ''.join(
        f'<span><i style="background:{STATUS_COLORS.get(status, "#515a66")}" aria-hidden="true"></i>{esc(status)}</span>'
        for status in statuses) + '</div>\n')
    out.append(f'\n| {label} | ' + ' | '.join(esc(s) for s in statuses) + ' | total |\n')
    out.append('|---|' + '---:|' * (len(statuses) + 1) + '\n')
    for r in rows:
        out.append(f'| {esc(r["date"][:16].replace("T", " "))} | ' + ' | '.join(str(r.get(s) or 0) for s in statuses) + f' | {r.get("n")} |\n')
    return ''.join(out) + '\n'


def status_count_chart(counts, label="system", links=None):
    """The bar chart of status counts {name: Counter} with its legend and table (see status_chart); `links` maps a name
    to the page it opens (a system's page), in the chart and in the table."""
    links = links or {}
    present = {status for c in counts.values() for status in c}
    order = (*STATUSES, "verified_symbolic")
    statuses = [s for s in order if s in present] + sorted(present - set(order))
    left, plot_width, top, row_height = 190, 600, 32, 36
    height = top + row_height * len(counts) + 12
    out = ['<div class="operation-chart-scroll"><svg class="operation-chart status-chart" '
           f'viewBox="0 0 900 {height}" role="img" aria-label="Answer statuses by {label}; counts follow in a table">',
           f'<text x="{left}" y="17" font-size="12">0%</text>',
           f'<text x="{left + plot_width}" y="17" font-size="12" text-anchor="end">100% of recorded cases</text>']
    for i, (system, c) in enumerate(counts.items()):
        total = sum(c.values())
        y = top + i * row_height
        name = f'<text x="{left - 10}" y="{y + 15}" text-anchor="end" font-size="13">{esc(system)}</text>'
        out.append(f'<a href="{esc(links[system])}">{name}</a>' if system in links else name)
        x = left
        for status in statuses:
            n = c[status]
            if not n:
                continue
            w = plot_width * n / total
            color = STATUS_COLORS.get(status, "#515a66")
            out.append(f'<rect x="{x:.3f}" y="{y}" width="{w:.3f}" height="22" fill="{color}">'
                       f'<title>{esc(system)}: {esc(status)} {n}/{total}</title></rect>')
            if w >= 28:
                out.append(f'<text x="{x + w / 2:.3f}" y="{y + 15}" text-anchor="middle" '
                           f'font-size="12" style="fill:white">{n}</text>')
            x += w
        out.append(f'<text x="{left + plot_width + 10}" y="{y + 15}" font-size="12">{total} cases</text>')
    out.append('</svg></div>')
    out.append('<div class="status-chart-legend">' + ''.join(
        f'<span><i style="background:{STATUS_COLORS.get(status, "#515a66")}" aria-hidden="true"></i>{esc(status)}</span>'
        for status in statuses) + '</div>\n')
    out.append(f'\n| {label} | ' + ' | '.join(esc(s) for s in statuses) + ' | total |\n')
    out.append('|---|' + '---:|' * (len(statuses) + 1) + '\n')
    for system, c in counts.items():
        cell = f"[{esc(system)}]({links[system]})" if system in links else esc(system)
        out.append(f'| {cell} | ' + ' | '.join(str(c[s]) for s in statuses) + f' | {sum(c.values())} |\n')
    return ''.join(out) + '\n'


def svg_operation_bars(operation, metrics):
    """One median bar per system, with quartile whiskers and explicit coverage."""
    width, left, plot_width, row_height, top = 1000, 190, 450, 33, 38
    height = top + row_height * len(metrics) + 25
    upper = max((q[2] for _, _, _, q in metrics if q), default=0)
    scale = lambda t: left + plot_width * t / upper if upper else left
    title = html.escape(f"{operation}: median verified time by system", quote=True)
    out = [f'<div class="operation-chart-scroll"><svg class="operation-chart" viewBox="0 0 {width} {height}" '
           f'role="img" aria-label="{title}">',
           f'<line x1="{left}" y1="{top - 7}" x2="{left}" y2="{height - 18}" stroke="currentColor" opacity=".35"/>',
           f'<text x="{left}" y="19" font-size="12">0 s</text>',
           f'<text x="{left + plot_width}" y="19" text-anchor="end" font-size="12">{esc(fmt_time(upper)) if upper else "0 s"}</text>']
    for i, (system, n, k, q) in enumerate(metrics):
        y = top + i * row_height + 10
        out.append(f'<text x="{left - 10}" y="{y + 4}" text-anchor="end" font-size="13">{esc(system)}</text>')
        if q is None:
            reason = "no attempts" if not n else "median omitted"
            label = f"{k}/{n} verified; {reason}"
        else:
            q1, median, q3 = q
            bar_width = max(0, scale(median) - left)
            out.append(f'<rect x="{left}" y="{y - 7}" width="{bar_width:.2f}" height="14" fill="#3174ae"/>')
            out.append(f'<line x1="{scale(q1):.2f}" x2="{scale(q3):.2f}" y1="{y}" y2="{y}" stroke="currentColor" stroke-width="2"/>'
                       f'<line x1="{scale(q1):.2f}" x2="{scale(q1):.2f}" y1="{y - 5}" y2="{y + 5}" stroke="currentColor" stroke-width="2"/>'
                       f'<line x1="{scale(q3):.2f}" x2="{scale(q3):.2f}" y1="{y - 5}" y2="{y + 5}" stroke="currentColor" stroke-width="2"/>')
            label = f"{k}/{n} verified; {fmt_time(median)} [{fmt_time(q1)}, {fmt_time(q3)}]"
        out.append(f'<text x="{left + plot_width + 14}" y="{y + 4}" font-size="12">{esc(label)}</text>')
    out.append('</svg></div>')
    return "\n".join(out) + "\n"


def svg_dotplot(by_idx, systems, categories=None, title="", width=760):
    """A dot plot: one row per case, time on a log x axis, one marker per system; filled when verified,
    hollow when the system returned something it did not solve, absent when it has no such operation."""
    solved = SOLVED_STATUSES
    shown = SOLVED_STATUSES | {"wrong", "unverified", "unsolved", "error", "timeout"}
    rows = sorted(by_idx)
    times = [etime(r) for i in rows for s in systems if (r := by_idx[i].get(s)) and r["status"] in shown and etime(r) == etime(r) and etime(r) > 0]
    if not times:
        return ""
    x0, x1 = math.log10(min(times)), math.log10(max(times))
    x1 = x1 if x1 > x0 else x0 + 1
    rh = 9
    ml, mr, mt, mb = 230, 110, 34, 30
    pw = width - ml - mr
    height = mt + rh * len(rows) + mb
    X = lambda t: ml + (math.log10(t) - x0) / (x1 - x0) * pw
    out = [f'<svg class="chart dotplot" viewBox="0 0 {width} {height}" width="100%" role="img" aria-label="{esc(title)}">',
           f'<text x="{ml}" y="16" font-size="12" font-weight="600">{esc(title)}</text>']
    # x grid at powers of ten
    for e in range(math.floor(x0), math.ceil(x1) + 1):
        x = X(10 ** e)
        if ml <= x <= ml + pw:
            out.append(f'<line x1="{x:.1f}" y1="{mt}" x2="{x:.1f}" y2="{mt + rh * len(rows)}" stroke="#ddd"/>'
                       f'<text x="{x:.1f}" y="{height - 12}" font-size="10" text-anchor="middle">1e{e}</text>')
    out.append(f'<text x="{ml + pw / 2:.0f}" y="{height - 1}" font-size="10" text-anchor="middle">seconds (warm, else first call)</text>')
    prev_cat = None
    for k, i in enumerate(rows):
        y = mt + rh * k + rh / 2
        e = by_idx[i]
        cat = categories.get(i) if categories else None
        if categories and cat != prev_cat:
            k > 0 and out.append(f'<line x1="{ml}" y1="{mt + rh * k:.1f}" x2="{ml + pw}" y2="{mt + rh * k:.1f}" stroke="#999"/>')
            out.append(f'<text x="{ml + pw + 6}" y="{y + 3:.1f}" font-size="9" fill="#555">{esc(cat)}</text>')
            prev_cat = cat
        label = e["case"] if len(e["case"]) <= 40 else e["case"][:38] + "…"
        out.append(f'<text x="{ml - 6}" y="{y + 3:.1f}" font-size="8" text-anchor="end">{esc(label)}</text>')
        for j, sname in enumerate(systems):
            r = e.get(sname)
            if r is None or r["status"] not in shown:
                continue
            t = etime(r)
            if not (t == t and t > 0):
                t = 10 ** x1
            color = PALETTE[j % len(PALETTE)]
            fill = color if r["status"] in solved else "none"
            out.append(f'<circle cx="{X(t):.1f}" cy="{y:.1f}" r="2.6" fill="{fill}" stroke="{color}" stroke-width="1.2">'
                       f'<title>{esc(sname)} · {esc(e["case"])} · {esc(r["status"])} · {fmt_time(t)}</title></circle>')
    for j, sname in enumerate(systems):
        lx = ml + j * (pw / max(1, len(systems)))
        out.append(f'<circle cx="{lx + 5:.0f}" cy="27" r="3" fill="{PALETTE[j % len(PALETTE)]}"/><text x="{lx + 12:.0f}" y="30" font-size="10">{esc(sname)}</text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


class Site:
    def __init__(self, root, base_url=None):
        self.root = pathlib.Path(root)
        # Match the same override used by Hugo when building previews.
        self.base_url = (base_url or os.environ.get("HUGO_BASEURL") or DEFAULT_SITE).rstrip("/") + "/"
        res = self.root / "results"
        ref = res / "REFERENCE"
        self.reference = ref.read_text(encoding="utf-8").strip() if ref.exists() else ""
        self.hosts = {}            # host -> bench -> system -> [rows]; one directory per host under results/
        self.machines = {}         # host -> blocks of its machine.txt
        for hostdir in sorted(p for p in res.iterdir() if p.is_dir()) if res.exists() else []:
            results = {}
            for p in sorted(hostdir.glob("*.tsv")):
                for r in read_tsv(p):
                    if r["case"] == "_load":
                        continue
                    r["system"] = SYSTEM_LABELS.get(r["system"], r["system"])
                    results.setdefault(r["bench"], {}).setdefault(r["system"], []).append(r)
            if results or (hostdir / "machine.txt").exists():
                self.hosts[hostdir.name] = results
                self.machines[hostdir.name] = self.read_machine(hostdir / "machine.txt")
        if self.reference not in self.hosts:
            self.reference = next(iter(self.hosts), "")
        self.results = self.hosts.get(self.reference, {})     # the published numbers: the reference host
        self.view_of = None        # set on a host view (Site.host_view): the host whose pages these are
        self.up = "../../"         # from a bench page to the site root
        self.machine = self.machines.get(self.reference, [])
        self.run_starts = {}
        # the versions each run recorded: (host, bench, system, run) and, for rows without a run id, the last
        # block of (host, bench, system); a block without a system (the first runs) is (host, bench, None)
        self.run_versions, self.last_versions, self.run_blocks = {}, {}, {}
        for host, blocks in self.machines.items():
            for date, data in blocks:
                if data.get("bench"):
                    system = SYSTEM_LABELS.get(data["system"], data["system"]) if data.get("system") else None
                    text = machine_versions(data)
                    if data.get("run_id") and system:
                        self.run_versions[(host, data["bench"], system, data["run_id"])] = text
                        self.run_blocks[(host, data["bench"], system, data["run_id"])] = data
                    self.last_versions[(host, data["bench"], system)] = text
        self.environments = {h: self.read_environment(self.root / "results" / h / "environment.txt") for h in self.machines}
        for host, blocks in self.machines.items():
            for date, data in blocks:
                if all(data.get(k) for k in ("bench", "system", "run_id")):
                    key = (host, data["bench"], SYSTEM_LABELS.get(data["system"], data["system"]), data["run_id"])
                    self.run_starts[key] = min(self.run_starts.get(key, date), date)
        self.categories = self.read_categories()
        self._task_cache = {}
        self.history = read_history(self.root / "results" / "history.tsv")
        self.disclosures = read_disclosures(self.root / "docs" / "disclosures.tsv")
        self.system_links = read_system_links(self.root / "docs" / "systems.tsv")
        self.planned = read_planned(self.root / "docs" / "planned.tsv")
        self.results_commit = self.git_results_commit()

    def git_results_commit(self):
        """(short hash, date) of the last commit that changed results/, or None outside a git checkout."""
        try:
            out = subprocess.run(["git", "log", "-1", "--format=%h %cI", "--", "results"], cwd=self.root,
                                 capture_output=True, text=True, check=True).stdout.split()
            return (out[0], out[1]) if len(out) == 2 else None
        except (OSError, subprocess.CalledProcessError):
            return None

    def data_stamp(self):
        """The site-kit data stamp: the run the numbers come from and the commit of the results (no build time, so
        that two builds of one commit are identical)."""
        run = self.last_date()[:10]
        s = f"Data from the run of {esc(run)}" if run else "Data"
        if self.reference:
            s += f" on the host <code>{esc(self.reference)}</code>"
        if self.results_commit:
            h, d = self.results_commit
            s += f', results commit <a href="{REPO}/commit/{esc(h)}"><code>{esc(h)}</code></a> ({esc(d[:10])})'
        return f'<p class="data-stamp">{s}.</p>'

    # -- inputs -------------------------------------------------------------
    def read_machine(self, p):
        """Blocks of a machine.txt: list of (date, {key: value})."""
        blocks = []
        if not p.exists():
            return blocks
        for line in p.read_text(encoding="utf-8").splitlines():
            if line.startswith("# "):
                blocks.append((line[2:].strip(), {}))
            elif "\t" in line and blocks:
                k, v = line.split("\t", 1)
                blocks[-1][1][k] = v
        return blocks

    def read_environment(self, p):
        """flake_rev, nixpkgs_rev and the capture date of a host's environment.txt (it holds the last capture only)."""
        env = {}
        if p.exists():
            for line in p.read_text(encoding="utf-8").splitlines()[:5]:
                if line.startswith("# environment capture "):
                    env["captured"] = line[len("# environment capture "):].strip()
                elif line.startswith(("flake_rev ", "nixpkgs_rev ")):
                    k, v = line.split(" ", 1)
                    env[k] = v.strip()
        return env

    def run_section(self, key, system, row):
        """What a reader needs to reproduce one result: the run, the harness commit, the machine, Julia, Nix, the
        submodules, the versions, the time limit and the command that reruns the case."""
        host = self.reference
        out = "#### Run\n\n"
        block = self.run_blocks.get((host, key, system, row.get("run", "")))
        if not row.get("run"):
            out += ("No run id was recorded for this result (files written before 2026-11-20); the versions below are the "
                    "last recorded for this bench and system on this host.\n\n")
        elif block is None:
            out += f"The run `{esc(row['run'])}` left no block in `results/{esc(host)}/machine.txt`.\n\n"
        out += "| | |\n|---|---|\n"
        if row.get("run"):
            out += f"| run | `{esc(row['run'])}` |\n"
        out += f"| date | {esc(self.result_date(key, system, row))} |\n"
        kv = block or {}
        if kv.get("harness_commit"):
            c = kv["harness_commit"]
            out += f"| harness | [`{esc(c[:7])}`]({REPO}/commit/{esc(c)})" + (" (uncommitted changes)" if kv.get("harness_dirty") == "true" else "") + " |\n"
        machine = ", ".join(x for x in (kv.get("cpu", ""), f"{kv['memory_GiB']} GiB" if kv.get("memory_GiB") else "") if x)
        out += f"| host | `{esc(host)}`" + (f": {esc(machine)}" if machine else "") + " |\n"
        if kv.get("julia"):
            threads = kv.get("julia_threads", "")
            out += f"| Julia | {esc(kv['julia'])}" + (f", {esc(threads)} thread{'s' if threads != '1' else ''}" if threads else "") + " |\n"
        env = self.environments.get(host, {})
        if kv.get("harness_commit"):
            if env.get("flake_rev") == kv["harness_commit"]:
                out += (f"| Nix | `flake.lock` of the harness commit, nixpkgs `{esc(env.get('nixpkgs_rev', '')[:12])}` "
                        f"(captured {esc(env.get('captured', ''))}) |\n")
            else:
                out += "| Nix | `flake.lock` of the harness commit (the host's `environment.txt` captured another commit) |\n"
        subs = [f"{name} submodule `{esc(kv[k][:12])}`" for k, name in (("giac_jl_commit", "Giac.jl"), ("osr_commit", "OSR"))
                if kv.get(k)]
        if subs:
            out += "| submodules | " + "; ".join(subs) + " |\n"
        out += f"| versions | {esc(self.result_versions(key, system, row))} |\n"
        if kv.get("load_avg"):
            out += f"| load before the run | {esc(kv['load_avg'])}" + (f" (calibration {esc(kv['calibration_s'])} s)" if kv.get("calibration_s") else "") + " |\n"
        if key in TIMEOUTS:
            var, default = TIMEOUTS[key]
            out += f"| time limit | `{var}`, {default} s by default in `run_all.jl` (the run's own value is not recorded) |\n"
        out += "\n"
        cmd = rerun_command(key, system, row["idx"])
        if cmd:
            checkout = f"git checkout {kv['harness_commit']}\n" if kv.get("harness_commit") else ""
            out += ("To rerun this case (in `nix develop`, from a clone of the repository; see the "
                    f"[methodology]({self.up}../methodology/)):\n\n" + fence(checkout + cmd) + "\n")
        return out

    def read_categories(self):
        """Problem index -> category name for bench E, from E_suite/problems.jl."""
        p = self.root / "E_suite" / "problems.jl"
        if not p.exists():
            return {}
        txt = p.read_text(encoding="utf-8")
        m = re.search(r"const CAT = \[(.*?)\]\n", txt, re.S)
        names = re.findall(r'"([^"]+)"', m.group(1)) if m else []
        cats = {}
        for i, cm in enumerate(re.finditer(r'^\s+P\(CAT\[(\d+)\], "([^"]+)"', txt, re.M), 1):
            k = int(cm.group(1))
            cats[i] = names[k - 1] if 0 < k <= len(names) else str(k)
        return cats

    def statement_tex(self, key, idx, name):
        """Display LaTeX of the problem, or None: bench E from E_suite/statements.tsv,
        F and H from the integrand text of their input files, G from the polynomial system, B, D, I from the case name."""
        if key == "E_suite":
            if not hasattr(self, "_e_tex"):
                self._e_tex = {}
                p = self.root / "E_suite" / "statements.tsv"
                if p.exists():
                    k = 0
                    for line in p.read_text(encoding="utf-8").splitlines():
                        if line.startswith("#") or line.startswith("name\t") or "\t" not in line:
                            continue
                        k += 1
                        n, l = line.split("\t", 1)
                        self._e_tex[k] = (n, l)     # one row per problem, in the order of E_suite/problems.jl
            row = self._e_tex.get(idx)
            return row[1] if row and row[0] == name else None
        if key == "F_integration":
            if not hasattr(self, "_f_rows"):
                self._f_rows = {}
                p = self.root / "F_integration" / "sample.tsv"
                if p.exists():
                    for line in p.read_text(encoding="utf-8").splitlines()[1:]:
                        f = line.split("\t")
                        if len(f) == 7:
                            self._f_rows[int(f[0])] = (f[3], f[4], f[6])
                row = self._f_rows.get(idx)
            else:
                row = self._f_rows.get(idx)
            if row:
                lhs = latexify.integral(row[0], row[1])
                rhs = latexify.latexify(row[2]) if "Unintegrable" not in row[2] and "CannotIntegrate" not in row[2] else None
                return (lhs + " = " + rhs) if lhs and rhs and len(rhs) < 400 else lhs
            return None
        if key == "H_osr":
            if not hasattr(self, "_h_rows"):
                self._h_rows = {}
                p = self.root / "H_osr" / "rules.tsv"
                if p.exists():
                    for line in p.read_text(encoding="utf-8").splitlines():
                        f = line.split("\t")
                        if len(f) == 9 and not line.startswith(("#", "id\t")):
                            self._h_rows[f[0]] = f[5]
                # the integrands with an equation of the rule's conditions put in (H_osr/equalities.jl)
                p = self.root / "H_osr" / "equalities.tsv"
                if p.exists():
                    for line in p.read_text(encoding="utf-8").splitlines()[1:]:
                        f = line.split("\t")
                        self._h_rows[f[0]] = f[3]
            rid = name.split(" ", 1)[0]
            integrand = self._h_rows.get(rid)
            return latexify.integral(integrand) if integrand else None
        if key == "G_groebner":
            if not hasattr(self, "_g_sys"):
                self._g_sys = {}
                for p in (self.root / "G_groebner" / "inputs.jl", self.root / "G_groebner" / "hard_inputs.jl"):
                    if not p.exists():
                        continue
                    txt = p.read_text(encoding="utf-8")
                    for m in re.finditer(r'name = "([^"]+)", vars = \[([^\]]*)\],(?: budget = [0-9]+,)?\s*polys = \[(.*?)\]\)', txt, re.S):
                        polys = re.findall(r'"([^"]+)"', m.group(3))
                        self._g_sys[m.group(1)] = polys
            sysname = name.split(" over ")[0]
            polys = self._g_sys.get(sysname)
            if polys:
                return "\\begin{aligned}" + " \\\\ ".join(latexify.latexify(q.replace("//", "/")) + " &= 0" for q in polys[:12]) + \
                       (" \\\\ \\ldots" if len(polys) > 12 else "") + "\\end{aligned}"
            return None
        # B, D, I: "op expression" in the case name
        parts = name.split(" ", 1)
        if len(parts) == 2 and parts[0].isalpha():
            t = latexify.latexify(parts[1])
            if not t.startswith("\\text{"):
                return "\\operatorname{" + parts[0] + "}\\left(" + t + "\\right)"
        return None

    def task_sources(self, key):
        """system label -> {case name: source text} from the task files (bench E) or the problem file (B, D, I):
        the code the adapter runs for the case, shown when the run recorded no input."""
        if key in self._task_cache:
            return self._task_cache[key]
        out = {}
        if key == "E_suite":
            for sk, label in (("giac", "Giac.jl"), ("sympy", "SymPy"), ("sympy", "Bela"), ("symbolics", "Symbolics.jl"), ("symj", "SymJ.jl")):
                p = self.root / "E_suite" / f"tasks_{sk}.jl"
                if not p.exists():
                    continue
                txt = p.read_text(encoding="utf-8")
                d = {}
                if sk == "giac":
                    for m in re.finditer(r'^task!\("((?:[^"\\]|\\.)*)",\s*(.*?)(?=^task!\(|\Z)', txt, re.M | re.S):
                        src = m.group(2).strip()
                        d[m.group(1)] = (src[:-1] if src.endswith(")") else src).strip()   # the closing paren of task!(
                else:
                    for m in re.finditer(r'^    "((?:[^"\\]|\\.)*)" => (.*?)(?=^    "(?:[^"\\]|\\.)*" =>|^\)|\Z)', txt, re.M | re.S):
                        d[m.group(1)] = m.group(2).strip().rstrip(",").strip()
                out[label] = d
        else:
            p = self.root / key / "problems.jl"
            if p.exists():
                txt = p.read_text(encoding="utf-8")
                d = {}
                for m in re.finditer(r'^\s+P\((?:CAT\[\d+\], )?"((?:[^"\\]|\\.)*)",\s*(.*?)(?=^\s+P\(|^\]|\Z)', txt, re.M | re.S):
                    d[m.group(1)] = "P(\"" + m.group(1) + "\", " + m.group(2).strip().rstrip(",").strip()
                for label in SYSTEM_LABELS.values():
                    out[label] = d
        self._task_cache[key] = out
        return out

    def versions(self):
        """Package -> (version, date), from the last machine block of each bench."""
        seen = {}
        for date, kv in self.machine:
            for k, v in kv.items():
                if k not in FIXED_KEYS:
                    seen[k] = (v.strip('"'), date)
        return seen

    def last_date(self):
        return max((d for d, _ in self.machine), default="")

    def ncases_by_bench(self):
        """Bench -> number of cases, a case being an index of the bench (two cases may share a name) counted once
        whatever the number of systems that ran it."""
        return {key: len({r["idx"] for rows in systems.values() for r in rows}) for key, systems in self.results.items()}

    def ncases(self):
        return sum(self.ncases_by_bench().values())

    def systems(self):
        return sorted({s for systems in self.results.values() for s in systems})

    def packages(self):
        """Distinct packages and systems behind the system columns."""
        return sorted({package(s)[1] for s in self.systems()})

    def packages_by_kind(self):
        """{"julia": [Julia packages], "external": [other systems]} behind the system columns of the results."""
        out = {"julia": set(), "external": set()}
        for s in self.systems():
            kind, name = package(s)
            out[kind].add(name)
        return {k: sorted(v) for k, v in out.items()}

    def systems_sentence(self):
        """The systems of the results in words: 'Julia packages (A, B) and other systems (C, SageMath driving D and E)'."""
        pk = self.packages_by_kind()
        engines = sorted({s.split("/", 1)[1] for s in self.systems() if s.startswith("Sage/")})
        ext = [f"SageMath driving {', '.join(engines)}" if n == "SageMath" and engines else n for n in pk["external"]]
        parts = []
        if pk["julia"]:
            parts.append(f"Julia packages ({', '.join(pk['julia'])})")
        if ext:
            parts.append(f"other systems ({'; '.join(ext)}) driven as processes from the same harness")
        return " and ".join(parts) if parts else "no system yet"

    def system_key(self, key, label):
        """The file key of a system label: results/<bench>_<key>.tsv (the inverse of SYSTEM_LABELS, else the label itself)."""
        hostdir = self.root / "results" / self.reference
        for k, v in SYSTEM_LABELS.items():
            if v == label and (hostdir / f"{key}_{k}.tsv").exists():
                return k
        for p in hostdir.glob(f"{key}_*.tsv"):
            rows = read_tsv(p)
            if rows and SYSTEM_LABELS.get(rows[-1]["system"], rows[-1]["system"]) == label:
                return p.name[len(key) + 1:-4]
        return label.lower()

    # benches whose answers have a separately timed self-check (verify_status)
    VERIFIED_BENCHES = ("F_integration", "H_osr")

    def has_self_check(self, key, host=None):
        rows = (r for s in self.hosts.get(host or self.reference, {}).get(key, {}).values() for r in s)
        return any(r.get("verify_status") for r in rows)

    def self_check_hosts(self, key):
        """Hosts other than the reference whose files of this bench have a self-check: they get their own pages."""
        return [h for h in self.hosts if h != self.reference and self.has_self_check(key, h)]

    def host_view(self, host):
        """The same site seen from another host, for that host's own bench pages under results/<host>/."""
        v = copy.copy(self)
        v.reference, v.view_of, v.up = host, host, "../../../"
        v.results, v.machine = self.hosts[host], self.machines.get(host, [])
        v._task_cache = {}
        return v

    def host_note(self, key):
        """The line a bench page gives about hosts: whose numbers these are, and where the self-check is."""
        if self.view_of:
            return (f"This page shows the host `{esc(self.view_of)}`, not the reference host: the reference numbers are on the "
                    f"[reference page]({self.up}results/{key.lower()}/), the hosts are compared on the [Hosts]({self.up}docs/hosts/) page.\n\n")
        if key in self.VERIFIED_BENCHES and not self.has_self_check(key):
            others = self.self_check_hosts(key)
            out = (f"The files of the reference host `{esc(self.reference)}` were written before the integration self-check, "
                   "so this page has no self-check column")
            if others:
                out += "; the self-check of every answer is on the pages of " + ", ".join(
                    f"[`{esc(h)}`]({self.up}results/{esc(h)}/{key.lower()}/)" for h in others)
            return out + ".\n\n"
        return ""

    def result_versions(self, bench, system, row):
        """The versions of the run that produced a result: its run's block, else (no run id in the row) the last
        block of its bench and system, else a block of the bench naming no system if the bench has only this system."""
        host = self.reference
        text = self.run_versions.get((host, bench, system, row.get("run", "")))
        if text is None and not row.get("run"):
            text = self.last_versions.get((host, bench, system))
            if text is None and len(self.results.get(bench, {})) == 1:
                text = self.last_versions.get((host, bench, None))
        return text or "not recorded"

    def system_url(self, label, up):
        """The address of a system's page from a page `up` from the site root, or None (no page for that label)."""
        label = self.SYSTEM_ALIASES.get(label, label)
        if not hasattr(self, "_system_set"):
            self._system_set = set(self.system_names())
        return f"{up}results/systems/{system_slug(label)}/" if label in self._system_set else None

    def system_cell(self, label, up, shown=None):
        """A table cell naming a system, linked to its page (user, 2026-12-05: every system column opens the system)."""
        url = self.system_url(label, up)
        text = esc(shown if shown is not None else label)
        return f"[{text}]({url})" if url else text

    def history_system(self, key):
        """The system label of a history row's key, its hard tier of bench G included (`hard_giac` is Giac.jl)."""
        label = history_label(key[len("hard_"):] if key.startswith("hard_") else key)
        return self.SYSTEM_ALIASES.get(label, label)

    def history_rows(self, system):
        """The rows of results/history.tsv of a system, on every host and bench (the hard tier of bench G included)."""
        return [r for r in self.history if self.history_system(r["system"]) == system]

    def versions_tested(self, system):
        """Every version set of a system in results/history.tsv (append-only), over every host and bench, in the order
        it was first tested: [(versions, first date, last date, hosts, benches)]."""
        seen = {}
        for r in self.history:            # sorted by date
            if not r.get("versions", "").strip():
                continue
            if self.history_system(r["system"]) != system:
                continue
            v = history_versions(r["versions"])
            e = seen.setdefault(v, {"first": r["date"], "last": r["date"], "hosts": [], "benches": []})
            e["last"] = r["date"]
            if r["host"] not in e["hosts"]:
                e["hosts"].append(r["host"])
            if r["bench"] not in e["benches"]:
                e["benches"].append(r["bench"])
        # a run that recorded fewer packages (bench C names no wrapper library) is not a new version: its set, a strict
        # subset of another's, counts with that one
        items = {v: set(v.split("; ")) for v in seen}
        for v in list(seen):
            whole = next((w for w in seen if w != v and items[v] < items[w]), None)
            if whole:
                e, f = seen.pop(v), seen[whole]
                f["first"], f["last"] = min(f["first"], e["first"]), max(f["last"], e["last"])
                f["hosts"] += [h for h in e["hosts"] if h not in f["hosts"]]
                f["benches"] += [b for b in e["benches"] if b not in f["benches"]]
        return sorted(((v, e["first"], e["last"], e["hosts"], e["benches"]) for v, e in seen.items()), key=lambda t: t[1])

    def result_date(self, bench, system, row):
        """Use the case timestamp, or the matching worker start, never a different run's date."""
        if row.get("recorded_at_utc"):
            return "recorded " + row["recorded_at_utc"]
        start = self.run_starts.get((self.reference, bench, system, row.get("run", "")))
        return "run started " + start + " (local time)" if start else "date not recorded"

    def host_index(self, host, keys):
        out = front(f"Host {host}", 40)
        out += (f"Bench pages of the host `{esc(host)}`, with the integration self-check that the reference host's files do not "
                f"have. The reference numbers are on the [Results](../) pages; the hosts are compared on the "
                f"[Hosts](../../docs/hosts/) page.\n\n")
        for key in keys:
            title, desc = BENCHES.get(key, (key, ""))
            out += f"### [{title}]({key.lower()}/)\n\n{desc}\n\n"
        return out

    def by_case(self, key):
        """Case index -> {"case", "op", system: row} for a bench."""
        by_idx = {}
        for s in sorted(self.results[key]):
            for r in self.results[key][s]:
                by_idx.setdefault(r["idx"], {"case": r["case"], "op": r["op"]})[s] = r
        return by_idx

    # -- pages --------------------------------------------------------------
    def home(self):
        nb, nc, pk = len(self.results), self.ncases(), self.packages_by_kind()
        nj, ne = len(pk["julia"]), len(pk["external"])
        out = front("Computer algebra system benchmarks", 0)
        out += ('<p class="site-banner"><img src="brand/casbench-banner.svg" '
                'alt="CAS benchmarks: computer algebra systems compared; reproducible, verified, dated"></p>\n\n')
        out += '<p class="project-kicker">reproducible · verified · dated</p>\n\n'
        out += (f"Reproducible, verified and dated benchmarks of computer algebra systems, {self.systems_sentence()}: "
                f"the reproduced numbers of the {PAPER}.\n\n")
        out += self.data_stamp() + "\n\n"
        out += (f'<div class="disclaimer">\n\n**Disclaimer.** {esc(DISCLAIMER)}\n\n**Provenance.** {esc(PROVENANCE)}\n\n</div>\n\n')
        out += f"{self.coi_summary()} Every contributor's declaration and the relation to every system: [Disclosures](./disclosures/).\n\n"
        out += '<div class="sk-stats">\n'
        systems_label = f"systems: {nj} Julia package{'s' if nj != 1 else ''}, {ne} other{'s' if ne != 1 else ''}"
        for n, label, href in ((nb, "benches", "results/"), (nj + ne, systems_label, "docs/systems/"),
                               (nc, "cases", "results/"), (self.last_date()[:10] or "n/a", "last run", "docs/environment/")):
            out += f'<a class="sk-stat" href="{href}"><strong>{esc(n)}</strong><span>{label}</span></a>\n'
        out += "</div>\n\n"
        out += ("[Results](results/) · [Methodology](methodology/) · [Statuses](docs/statuses/) · [History](history/) · "
                "[Data](docs/data/) · [Systems](docs/systems/) · [Hosts](docs/hosts/)\n\n")
        others = [h for h in self.hosts if h != self.reference]
        out += (f"Every number comes from a script in the repository, run on fixed inputs, with every answer checked by a "
                f"system-neutral test. The numbers of this page and of the bench pages come from the host `{esc(self.reference)}` "
                f"(`results/REFERENCE`); " + (f"{len(others)} other host{'s' if len(others) > 1 else ''} "
                f"({', '.join('`' + esc(h) + '`' for h in others)}) ran the same benches: [Hosts](docs/hosts/) compares them."
                if others else "a run on another machine lands in its own directory under `results/` and is compared on the "
                "[Hosts](docs/hosts/) page.") + "\n\n")
        ncb = self.ncases_by_bench()
        out += (f"## Benches\n\nThe {nc} cases are the sum of the cases column: a case is counted once per bench, "
                "whatever the number of systems that ran it. A bench without a committed results file is listed without a count.\n\n"
                "| bench | cases | systems | what it measures |\n|---|---|---|---|\n")
        for key, (title, desc) in BENCHES.items():
            if key in self.results:
                out += f"| [{title}](results/{key.lower()}/) | {ncb[key]} | {len(self.results[key])} | {desc} |\n"
            else:
                out += f"| {title} | no run committed yet | | {desc} |\n"
        out += "\n## Sources\n\n" + "".join(f"- **{src}**, {lic}: {use}\n" for src, lic, use in SOURCES)
        out += ("\nThe site's own licences: code MIT, data and pages CC BY 4.0.\n\n"
                f"**Not reproduced here.** {esc(NOT_REPRODUCED)}\n")
        out += self.cite_section()
        out += f"\n[Repository]({REPO}) · Code MIT, data and pages CC BY 4.0\n"
        return out

    def cite_section(self):
        """'Cite' (site-kit SK-HOME-CITE), from CITATION.cff and the date of the last run (the data are dated: the citation says which run)."""
        c = read_citation(self.root / "CITATION.cff")
        if not c["authors"]:
            return ""
        names = []
        for a in c["authors"]:
            n = f"{a.get('given-names', '')} {a.get('family-names', '')}".strip()
            names.append(f"{esc(n)} ([ORCID {esc(a['orcid'].rsplit('/', 1)[-1])}]({esc(a['orcid'])}))" if a.get("orcid") else esc(n))
        year = (self.last_date() or (self.results_commit[1] if self.results_commit else ""))[:4] or "n.d."
        last = [a.get("family-names", "") for a in c["authors"]]
        bib_authors = " and ".join(f"{a.get('family-names', '')}, {a.get('given-names', '')}" for a in c["authors"])
        key = f"{(last[0] or 'casbench').lower()}{year}casbench"
        run = self.last_date()[:10]
        out = ("\n## Cite\n\n"
               f"{', '.join(names)}. *{esc(c['title'])}*. {esc(year)}. "
               f"Repository: {esc(c['repository-code'] or REPO)}; site: {esc(c['url'])}. "
               f"The numbers are dated: cite the run you used ({esc(run)} is the last one on this build). "
               f"Licences: {esc(', '.join(c['license']))} (code MIT, data and pages CC BY 4.0). "
               f"The same metadata are in [`CITATION.cff`]({BLOB}/CITATION.cff), which GitHub renders as APA and BibTeX.\n\n"
               "```bibtex\n"
               f"@misc{{{key},\n  author = {{{bib_authors}}},\n  title = {{{c['title']}}},\n  year = {{{year}}},\n"
               f"  howpublished = {{\\url{{{c['url'] or REPO}}}}},\n  note = {{Repository {c['repository-code'] or REPO}; run of {run}}}\n}}\n"
               "```\n")
        return out

    def results_index(self):
        out = front("Results", 1)
        out += "[Synthesis](synthesis/): verified counts and per-operation timings across systems.\n\n"
        out += "[By system](systems/): every bench for one system, with its cases and its counts on every host.\n\n"
        for key in self.results:
            title, desc = BENCHES.get(key, (key, ""))
            out += f"### [{title}]({key.lower()}/)\n\n{desc}\n\n"
        if "A_interfaces" not in self.results and (self.root / "A_interfaces" / "problems.jl").exists():
            out += "### [A. Interface paths](a_interfaces/)\n\nNo run committed yet.\n\n"
        if "J_rur" not in self.results and (self.root / "J_rur" / "problems.jl").exists():
            out += "### [J. Rational univariate representations](j_rur/)\n\nNo run committed yet.\n\n"
        return out

    def operation_groups(self, key, rows):
        # Supervisor timeouts can have no op; recover only an unambiguous op.
        op_by_idx = {}
        for system_rows in self.results[key].values():
            for r in system_rows:
                if r["op"]:
                    op_by_idx.setdefault(r["idx"], set()).add(r["op"])
        groups = {}
        for r in rows:
            candidates = op_by_idx.get(r["idx"], set())
            op = r["op"] or (next(iter(candidates)) if len(candidates) == 1 else "[unknown operation]")
            groups.setdefault(op, []).append(r)
        return groups

    def synthesis_page(self):
        out = front("Synthesis", 1)
        out += self.data_stamp() + "\n\n"
        out += ("A profile of the recorded runs, not a general verdict. Each fraction is verified / attempted; "
                "unavailable operations are excluded, while timeouts and other non-solved outcomes count as attempted. "
                "Times are medians with Q1 and Q3 for individual operations; no median is shown when fewer than half "
                "the attempted cases were solved or a solved time is missing. Follow a cell for operation details. "
                "Historical verified statuses include numeric checks. Self-check fractions use all solved cases as the denominator, "
                "with the number actually checked shown separately; median times cover successful self-checks only. "
                "An unsolved or wrong case may hide a benchmark error.\n\n")
        keys = [key for key in BENCHES if key != "J_rur" or key in self.results or
                (self.root / "J_rur" / "problems.jl").exists()]
        def bench_head(k, label):
            title = BENCHES.get(k, (k, ""))[0]
            return f'[{esc(label)}](../{k.lower()}/ "{esc(title)}")'
        heads = [bench_head(k, "A interfaces" if k == "A_interfaces" else k.split("_", 1)[0]) for k in keys]
        heads += [bench_head("F_integration", "F self-check"), bench_head("H_osr", "H self-check")]
        out += "| system | " + " | ".join(heads) + " |\n"
        out += "|---|" + "---|" * (len(keys) + 2) + "\n"
        aliases = {"Giac.jl ifactor": "Giac.jl"}
        all_systems = {aliases.get(s, s) for ss in self.results.values() for s in ss}
        for system in sorted(all_systems):
            cells = []
            for key in keys:
                systems = self.results.get(key, {})
                rows = systems.get(system) or next((v for s, v in systems.items() if aliases.get(s) == system), None)
                if not rows:
                    has_placeholder = key in ("J_rur", "A_interfaces") and (self.root / key / "problems.jl").exists()
                    cells.append(f"[not run](../{key.lower()}/)" if key in self.results or has_placeholder else "not run")
                    continue
                n, k, _ = operation_metrics(rows)
                groups = self.operation_groups(key, rows)
                label = f"{k}/{n} verified" if n else "no attempts"
                # Avoid a heterogeneous median; show compact per-operation timing
                # only where a bench has a small number of operation families.
                if len(groups) <= 6:
                    for op, rr in sorted(groups.items()):
                        op_n, op_k, q = operation_metrics(rr)
                        if q is not None:
                            label += f"; {op} {op_k}/{op_n}: {fmt_time(q[1])} [{fmt_time(q[0])}, {fmt_time(q[2])}]"
                        elif op_n:
                            label += f"; {op} {op_k}/{op_n}: median omitted"
                else:
                    label += "; operation details"
                skey = system if system in systems else next((s for s in systems if aliases.get(s) == system), system)
                cells.append(f"[{esc(label)}](../{key.lower()}/#{system_anchor(skey)})")
            for key in ("F_integration", "H_osr"):
                rows = self.results.get(key, {}).get(system)
                value = self_verification_summary(rows) if rows else "not run"
                cells.append(f"[{value}](../{key.lower()}/)" if key in self.results else value)
            out += f"| {self.system_cell(system, '../../')} | " + " | ".join(cells) + " |\n"
        return out

    # -- one page per system -------------------------------------------------
    SYSTEM_ALIASES = {"Giac.jl ifactor": "Giac.jl"}     # two columns of one system (bench C)

    def system_names(self):
        """Every system of every host, under one name per system."""
        return sorted({self.SYSTEM_ALIASES.get(s, s) for h in self.hosts.values() for ss in h.values() for s in ss})

    def system_columns(self, results, key, system):
        """(column label, rows) of a system on a bench: its own column and those it is an alias of."""
        return [(s, rows) for s, rows in sorted(results.get(key, {}).items()) if self.SYSTEM_ALIASES.get(s, s) == system]

    def system_sources(self, system):
        """The benchmark's own files for a system: its adapter, its helpers and its bench E task file, where they exist."""
        keys = [k for k, v in SYSTEM_LABELS.items() if v == system] or [system_slug(system).replace("-", "_")]
        paths = []
        for k in keys:
            paths.append(f"lib/adapters/{k}.jl")
            if k.startswith("sage_"):
                paths += ["lib/adapters/sage.jl", "lib/adapters/sage_server.py"]
            paths += {"computeengine": ["lib/adapters/ce_server.mjs"], "grobx": ["lib/adapters/grobx_runner.py"]}.get(k, [])
            paths.append(f"E_suite/tasks_{k}.jl")
        return [p for p in dict.fromkeys(paths) if (self.root / p).exists()]

    def system_links_section(self, system):
        rows = [r for r in self.system_links if r["system"] == system]
        out = ""
        if rows:
            out += "## Links\n\n| project | role | homepage | source |\n|---|---|---|---|\n"
            for r in rows:
                cell = lambda u: f"[{esc(url_text(u))}]({u})" if u else "--"
                out += f"| {esc(r['project'])} | {esc(r['role'])} | {cell(r['homepage'])} | {cell(r['source'])} |\n"
            out += "\n"
        sources = self.system_sources(system)
        if sources:
            out += ("How this benchmark drives it (the exact commands of every case are on the case pages): "
                    + ", ".join(f"[`{esc(p)}`]({BLOB}/{p})" for p in sources) + ".\n\n")
        return out

    def system_page(self, system, weight):
        out = front(system, weight, linkTitle=system)
        kind, name = package(system)
        what = (f"the Julia package {esc(name)}" if kind == "julia" else
                f"SageMath driving {esc(system.split('/', 1)[1])}" if system.startswith("Sage/") else f"the system {esc(name)}")
        out += (f"Every bench for {esc(system)} ({what}): "
                f"the numbers of the reference host `{esc(self.reference)}`, then the counts of the other hosts and every case. "
                "Versions are on the [Systems](../../../docs/systems/) page, the relation of the contributors to each system "
                "on the [Disclosures](../../../disclosures/) page. An unsolved or wrong case may hide a benchmark error.\n\n")
        out += self.system_links_section(system)
        timeline = self.history_rows(system)
        tested = self.versions_tested(system)
        if tested:
            out += ("## Versions tested\n\nEvery version of the system (with its wrapper and runtime) measured in a published "
                    "run, with the date it was first and last tested, on any host and bench, from the append-only "
                    "[History](../../../history/); each case below names the versions of its own run.\n\n"
                    "| versions | first tested | last tested | hosts | benches |\n|---|---|---|---|---|\n")
            for v, first, last, hosts, benches in tested:
                out += (f"| {esc(v)} | {esc(first[:10])} | {esc(last[:10])} | " + ", ".join(f"`{esc(h)}`" for h in hosts) + " | "
                        + ", ".join(dict.fromkeys(esc(BENCHES.get(b, (b, ""))[0].split(". ", 1)[0]) for b in sorted(benches))) + " |\n")
            out += "\n"
        keys = [k for k in BENCHES if self.system_columns(self.results, k, system)]
        if keys:
            out += f"## Answer statuses by bench\n\nOn the reference host `{esc(self.reference)}`.\n\n"
            out += status_chart({f"{BENCHES[k][0]}" + (f" ({c})" if len(cols) > 1 else ""): rows
                                 for k in keys for cols in [self.system_columns(self.results, k, system)] for c, rows in cols},
                                label="bench")
            out += "| bench | verified / attempted | median time by operation [Q1, Q3] | self-check |\n|---|---|---|---|\n"
            for k in keys:
                for c, rows in self.system_columns(self.results, k, system):
                    n, v, _ = operation_metrics(rows)
                    ops = []
                    for op, rr in sorted(self.operation_groups(k, rows).items()):
                        op_n, op_k, q = operation_metrics(rr)
                        ops.append(f"`{esc(op)}` {op_k}/{op_n}: " + (f"{fmt_time(q[1])} [{fmt_time(q[0])}, {fmt_time(q[2])}]" if q else "median omitted"))
                    shown = "; ".join(ops) if len(ops) <= 6 else f"{len(ops)} operations, on the bench page"
                    check = self_verification_summary(rows) if k in self.VERIFIED_BENCHES and self.has_self_check(k) else "--"
                    title = BENCHES[k][0] + (f" ({esc(c)})" if c != system else "")
                    out += f"| [{esc(title)}](../../{k.lower()}/) | {v}/{n} verified | {shown or '--'} | {check} |\n"
            out += "\n"
        else:
            out += f"No result for {esc(system)} on the reference host `{esc(self.reference)}`.\n\n"
        if timeline:
            out += ("## Answer statuses over time\n\nEvery run of each bench on every host, oldest first, from the "
                    "[History](../../../history/) (every verified kind counts as verified).\n\n")
            multi = len({r["host"] for r in timeline}) > 1
            for b in [k for k in BENCHES if any(r["bench"] == k for r in timeline)]:
                for key in sorted({r["system"] for r in timeline if r["bench"] == b}):
                    for h in sorted({r["host"] for r in timeline if r["bench"] == b and r["system"] == key}):
                        name = BENCHES[b][0] + (" (hard tier)" if key.startswith("hard_") else "") + (f" @{h}" if multi else "")
                        out += f"### {esc(name)}\n\n" + status_history_chart(
                            [r for r in timeline if r["bench"] == b and r["system"] == key and r["host"] == h])
        others = [h for h in self.hosts if h != self.reference]
        rows_hosts = [(k, h) for k in BENCHES for h in [self.reference] + others if self.system_columns(self.hosts[h], k, system)]
        if others and rows_hosts:
            hosts = [self.reference] + others
            out += ("## Hosts\n\nVerified / attempted on each host (statuses should agree across hosts; times scale with the "
                    "machine, see [Hosts](../../../docs/hosts/)).\n\n")
            out += "| bench | " + " | ".join(f"`{esc(h)}`" for h in hosts) + " |\n|---|" + "---|" * len(hosts) + "\n"
            for k in [k for k in BENCHES if any(kk == k for kk, _ in rows_hosts)]:
                cells = []
                for h in hosts:
                    cols = self.system_columns(self.hosts[h], k, system)
                    if not cols:
                        cells.append("")
                        continue
                    n = sum(operation_metrics(rows)[0] for _, rows in cols)
                    v = sum(operation_metrics(rows)[1] for _, rows in cols)
                    cell = f"{v}/{n} verified"
                    if h != self.reference and h in self.self_check_hosts(k):
                        cell = f"[{cell}](../../{esc(h)}/{k.lower()}/)"
                    cells.append(cell)
                out += f"| [{esc(BENCHES[k][0])}](../../{k.lower()}/) | " + " | ".join(cells) + " |\n"
            out += "\n"
        if keys:
            out += ("## Cases\n\nEvery case of the reference host, with its status and time (the minimum over repeated calls, "
                    "else the first call); follow a case for every system's answer.\n\n")
            for k in keys:
                verification = k in self.VERIFIED_BENCHES and self.has_self_check(k)
                for c, rows in self.system_columns(self.results, k, system):
                    title = BENCHES[k][0] + (f" ({c})" if c != system else "")
                    out += f"<details><summary>{esc(title)}: {len(rows)} cases</summary>\n\n<div class=\"filterable\" data-sticky-cols=\"2\">\n\n"
                    out += "| # | case | op | status | time |" + (" self-check |" if verification else "") + " versions |\n"
                    out += "|---|---|---|---|---|" + ("---|" if verification else "") + "---|\n"
                    for r in sorted(rows, key=lambda r: r["idx"]):
                        t = fmt_time(etime(r)) if r["status"] in TIMED_STATUSES else ""
                        vs = r.get("verify_status", "")
                        page = f"../../{k.lower()}/{slug(r['idx'], r['case'])}/"
                        answer = f"{page}#{system_anchor(r['system'])}"
                        out += (f"| {r['idx']} | [{esc(r['case'])}]({page}) | `{esc(r['op'])}` | "
                                f"[{badge(r['status'])}]({answer}) | {t} |" + (f" {f'[{badge(vs)}]({answer})' if vs else 'not measured'} |" if verification else "")
                                + f" {esc(self.result_versions(k, r['system'], r))} |\n")
                    out += "\n</div>\n\n</details>\n\n"
        return out

    def systems_index(self):
        out = front("By system", 2, linkTitle="By system")
        out += ("One page per system: its results on every bench, its cases, and its counts on every host. Verified / "
                f"attempted on the reference host `{esc(self.reference)}` (\"not run\" when the system has no column for "
                "that bench there).\n\n")
        keys = [k for k in BENCHES if k in self.results]
        heads = [f'[{esc(k.split("_", 1)[0])}](../{k.lower()}/ "{esc(BENCHES.get(k, (k, ""))[0])}")' for k in keys]
        out += "| system | " + " | ".join(heads) + " |\n|---|" + "---|" * len(keys) + "\n"
        for system in self.system_names():
            cells = []
            for k in keys:
                cols = self.system_columns(self.results, k, system)
                if not cols:
                    cells.append("not run")
                    continue
                n = sum(operation_metrics(rows)[0] for _, rows in cols)
                v = sum(operation_metrics(rows)[1] for _, rows in cols)
                cells.append(f"[{v}/{n}](../{k.lower()}/#{system_anchor(cols[0][0])})")
            out += f"| [{esc(system)}]({system_slug(system)}/) | " + " | ".join(cells) + " |\n"
        return out + "\n" + self.planned_section("../../")

    def bench_page(self, key, weight):
        systems = self.results[key]
        title, desc = BENCHES.get(key, (key, ""))
        names = sorted(systems)
        out = front(title, weight, linkTitle=title.split(". ", 1)[-1])
        out += f"{desc} Source: [`{key}/`]({BLOB}/{key}), results: [`results/`]({BLOB}/results).\n\n"
        out += ("Time shown: the minimum over repeated calls (warm; for a system run as a process, its own in-process time of "
                "the single call), else the first call. Type to filter, click a heading to sort, click a case for every answer, "
                "click a status for that system's input and output.\n\n")
        raw = ", ".join(f"[{esc(s)}]({self.up}data/{self.reference}/{key}_{self.system_key(key, s)}.tsv)" for s in names)
        if key == "G_groebner":
            hostdir = self.root / "results" / self.reference
            hard = sorted(hostdir.glob("G_groebner_hard_*.tsv"))
            if hard:
                raw += "; hard tier: " + ", ".join(f"[{esc(p.name)}]({self.up}data/{self.reference}/{p.name})" for p in hard)
                if any(p.name.endswith("_summary.tsv") for p in hard):
                    raw += (f" (summaries without the bases: the full files are assets of a [release]({REPO}/releases) of the "
                            f"repository, named with their checksums in [`SOURCES.tsv`]({self.up}data/{self.reference}/SOURCES.tsv))")
        out += f"Raw data (TSV, one file per system): {raw}; [all benches]({self.up}data/results.zip); [every file]({self.up}data/).\n\n"
        out += (f"Download the complete case table: [CSV]({self.up}data/{self.reference}/{key}.csv), "
                f"[XLSX]({self.up}data/{self.reference}/{key}.xlsx), [ODS]({self.up}data/{self.reference}/{key}.ods). "
                "The table's CSV export button also supports the current filters and sort order. "
                "Spreadsheet statuses link to their answers.\n\n")
        out += self.host_note(key)
        out += ("## Answer statuses by system\n\nEach bar shows the distribution of recorded case statuses for a system; "
                "segment labels are case counts. Percentages use all recorded cases, including unavailable operations; "
                "missing records are not counted. The table gives exact counts, including segments too small to label. "
                "Historical `verified` statuses can include numeric checks. An unsolved or wrong case may hide a benchmark error.\n\n")
        out += " ".join(f'<span id="{system_anchor(s)}"></span>' for s in names) + "\n\n"
        out += status_chart({name: systems[name] for name in names},
                            links={n: u for n in names for u in [self.system_url(n, self.up)] if u})
        timeline = [(s, [r for r in self.history if r["bench"] == key and r["host"] == self.reference
                         and self.history_system(r["system"]) == s]) for s in names]
        timeline = [(s, rs) for s, rs in timeline if len(rs) >= 2]
        if timeline:
            out += ("\n## Answer statuses over time\n\nStacked shares of answer statuses at a fixed 100% height, one "
                    "column per run, oldest first, from the [History](../../history/) (every verified kind counts as "
                    "verified). A system with a single run has no chart.\n\n")
            for j, (s, rs) in enumerate(timeline):
                if len(timeline) > 4:
                    out += f'<details{" open" if j == 0 else ""}><summary>{esc(s)}</summary>\n\n'
                    out += status_history_chart(rs) + "\n</details>\n\n"
                else:
                    out += f"### {esc(s)}\n\n" + status_history_chart(rs) + "\n"
        groups = {system: self.operation_groups(key, systems[system]) for system in names}
        operations = sorted({op for system in names for op in groups[system]})
        out += ("## Time by system\n\nEach bar is the median verified time for one operation; the whisker spans "
                "the first and third quartiles. Labels show verified / attempted and median [Q1, Q3]. "
                "Each operation has its own linear scale. A bar is omitted when fewer than half of attempted "
                "cases are verified or a verified time is missing; unavailable cases are excluded. "
                "No attempts means the system has no attempted case for that operation.\n\n")
        for i, op in enumerate(operations):
            metrics = [(system, *operation_metrics(groups[system].get(op, []))) for system in names]
            if len(operations) > 8:
                out += f'<details{" open" if i == 0 else ""}><summary>{esc(op)}</summary>\n\n'
            else:
                out += f"### {esc(op)}\n\n"
            out += svg_operation_bars(op, metrics) + "\n"
            if len(operations) > 8:
                out += "</details>\n\n"
        out += "## Operation metrics\n\nMedian [Q1, Q3] of verified times, shown only when at least half of attempted cases are verified and all verified times are available. Unavailable cases are excluded; other outcomes count as attempted.\n\n"
        out += "| system | operation | verified / attempted | median [Q1, Q3] |\n|---|---|---|---|\n"
        for system in names:
            for op, rows in sorted(groups[system].items()):
                n, k, q = operation_metrics(rows)
                timing = f"{fmt_time(q[1])} [{fmt_time(q[0])}, {fmt_time(q[2])}]" if q else "not shown: fewer than half solved or missing time" if n else "not shown: no attempts"
                out += f"| {self.system_cell(system, self.up)} | {esc(op)} | {k}/{n} | {timing} |\n"
        out += "\n<details><summary>Total warm time of verified cases (detail)</summary>\n\n"
        out += "| system | total warm time |\n|---|---|\n"
        for system in names:
            times = [r["t_warm_s"] for r in systems[system] if r["status"] in SOLVED_STATUSES and math.isfinite(r["t_warm_s"])]
            out += f"| {self.system_cell(system, self.up)} | {fmt_time(sum(times)) if times else 'no warm times'} |\n"
        out += "\nTotals include only verified cases with a recorded warm time; they are sensitive to slow cases and differing solved counts.\n\n</details>\n\n"
        by_idx = self.by_case(key)
        if len(names) > 1:
            out += ("Every case's time for every system, on a log scale: a filled mark is a verified answer, a hollow one a "
                    "case the system did not solve (wrong, unverified, unsolved, error or timeout) at the time it took, "
                    "no mark an operation the system does not have.\n\n")
            out += svg_dotplot(by_idx, names, self.categories if key == "E_suite" else None, f"{title}: time per case and system")
            out += "\n"
        out += ("Dates beside results are the UTC time the complete case record was written; for older files, "
                "the matching run start is shown in the machine's local time when available. "
                "A run can span several days; its start is not the case's exact time.\n\n")
        out += '<div class="filterable" data-sticky-cols="2">\n\n'
        cat = key == "E_suite" and self.categories
        verification = key in self.VERIFIED_BENCHES and self.has_self_check(key)
        headers = [h for s in names for h in ([esc(s), esc(s) + " self-check"] if verification else [esc(s)])]
        out += "| # | case |" + (" category |" if cat else "") + " op | " + " | ".join(headers) + " |\n"
        out += "|---|---|" + ("---|" if cat else "") + "---|" + "---|" * len(headers) + "\n"
        for i in sorted(by_idx):
            e = by_idx[i]
            cells = []
            for s in names:
                r = e.get(s)
                answer = f"{slug(i, e['case'])}/#{system_anchor(s)}"
                if r is None:
                    cells.append("")
                elif r["status"] == "unavailable":
                    cells.append(f"[{badge('unavailable')}]({answer})")
                else:
                    t = fmt_time(etime(r)) if r["status"] in TIMED_STATUSES else ""
                    cells.append(f"[{badge(r['status'])}" + (f" {t}" if t else "") + f"]({answer})")
                if r is not None:
                    cells[-1] += f"<br><small>{esc(self.result_date(key, s, r))}</small>"
                if verification:
                    vs = r.get("verify_status", "") if r else ""
                    vt = r.get("verify_time_s", math.nan) if r else math.nan
                    cells.append(f"[{badge(vs)}" + (f" {fmt_time(vt)}" if math.isfinite(vt) else "") + f"]({answer})" if vs else "not measured")
            out += (f"| {i} | [{esc(e['case'])}]({slug(i, e['case'])}/) |" + (f" {esc(self.categories.get(i, ''))} |" if cat else "")
                    + f" `{esc(e['op'])}` | " + " | ".join(cells) + " |\n")
        out += "\n</div>\n"
        return out

    def spreadsheet(self, key, path):
        """Export the same case table as CSV, XLSX and ODS, with a status and a time column per system (and the self-check
        where the page has it), each status linked to that system's answer on the case page."""
        names = sorted(self.results[key])
        by_idx = self.by_case(key)
        cat = key == "E_suite" and self.categories
        verification = key in self.VERIFIED_BENCHES and self.has_self_check(key)
        pages = f"{self.base_url}results/" + (f"{self.view_of}/" if self.view_of else "") + f"{key.lower()}/"
        header = ["#", "case"] + (["category"] if cat else []) + ["op"]
        widths = [6, 48] + ([20] if cat else []) + [14]
        for s in names:
            header += [s, f"{s} time (s)", f"{s} date"] + ([f"{s} self-check"] if verification else [])
            widths += [16, 12, 35] + ([16] if verification else [])
        rows = []
        for i in sorted(by_idx):
            e = by_idx[i]
            page = f"{pages}{slug(i, e['case'])}/"
            row = [i, (e["case"], page)] + ([self.categories.get(i, "")] if cat else []) + [e["op"]]
            for s in names:
                r = e.get(s)
                if r is None:
                    row += [None, None, None] + ([None] if verification else [])
                    continue
                answer = f"{page}#{system_anchor(s)}"
                row += [(r["status"], answer), etime(r) if r["status"] in TIMED_STATUSES else None, self.result_date(key, s, r)]
                if verification:
                    vs = r.get("verify_status", "")
                    row.append((vs, answer) if vs else "not measured")
            rows.append(row)
        fills = {st: TONE_FILLS[tone] for st, tone in BADGE_TONES.items() if tone in TONE_FILLS}
        path.parent.mkdir(parents=True, exist_ok=True)
        xlsx.write_xlsx(path, BENCHES.get(key, (key, ""))[0], header, rows, freeze_cols=2, status_fills=fills, widths=widths)
        ods.write_ods(path.with_suffix(".ods"), BENCHES.get(key, (key, ""))[0], header, rows, status_fills=fills)
        with path.with_suffix(".csv").open("w", encoding="utf-8", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(header)
            writer.writerows([[value[0] if isinstance(value, tuple) else value for value in row] for row in rows])

    def case_pages(self, key):
        """(directory, markdown) for every case of a bench: the statement, then each system's answer."""
        title, _ = BENCHES.get(key, (key, ""))
        pages = []
        for i, e in sorted(self.by_case(key).items()):
            name = e["case"]
            systems = [s for s in sorted(self.results[key]) if s in e]
            # out of the sidebar (Hextra lists every page of the section in it, on every page: with three thousand
            # cases that made each page 3 MB and the site 4 GB) and out of the search index (llms-full.txt has every
            # case as text); the bench page links every case
            out = front(f"{i}. {name}", i, yaml="sidebar:\n  exclude: true\nexcludeSearch: true", linkTitle=f"{i}. {name}"[:60])
            out += f"[{title}](../) · operation `{esc(e['op'])}`" + (f" · host `{esc(self.view_of)}`" if self.view_of else "")
            if key == "E_suite" and i in self.categories:
                out += f" · category *{esc(self.categories[i])}*"
            out += "\n\n"
            out += ("Dates marked **recorded** are UTC timestamps of the complete case record after verification. "
                    "For older results, **run started** is the worker start in local time, not the exact case time.\n\n")
            # the problem's own note is the one most systems share; error messages are each system's own
            notes = [] if key == "G_groebner" else [e[s]["note"] for s in systems if e[s]["note"] and not e[s]["note"].startswith(("check raised", "worker ", "rerun"))]
            asked = [n for n, _ in __import__("collections").Counter(notes).most_common(1)]
            if asked:
                out += f"**What is asked.** {esc(asked[0])}\n\n"
            verification = key in self.VERIFIED_BENCHES and self.has_self_check(key)
            groebner = key == "G_groebner"
            if groebner:
                out += ("Check time includes any checker compilation. Process peak RSS, where recorded, includes "
                        "the whole subprocess and is not directly comparable to an engine-only memory measurement.\n\n")
            out += "| system | status | first call | warm | date | versions |" + (" self-check | verification time |" if verification else "") + (" basis size | terms | check time | process peak RSS |" if groebner else "") + "\n"
            out += "|---|---|---|---|---|---|" + ("---|---|" if verification else "") + ("---|---|---|---|" if groebner else "") + "\n"
            for s in systems:
                r = e[s]
                extra = ""
                if verification:
                    vs, vt = r.get("verify_status", ""), r.get("verify_time_s", math.nan)
                    extra = f" {badge(vs) if vs else 'not measured'} | {fmt_time(vt) if math.isfinite(vt) else '--'} |"
                if groebner:
                    note = r.get("note", "")
                    def metric(pattern):
                        match = re.search(pattern, note)
                        return match.group(1) if match else None
                    size = metric(r"\bk=(\d+)")
                    terms = metric(r"\bterms=(\d+)")
                    check = metric(r"\bcheck_wall_s=(\d+(?:\.\d*)?(?:[eE][+-]?\d+)?)")
                    rss = metric(r"\bprocess_peak_rss_kib=(\d+)")
                    check_display = fmt_time(float(check)) if check else "--"
                    extra = f" {size or '--'} | {terms or '--'} | {check_display} | {rss + ' KiB' if rss else '--'} |"
                out += (f"| {self.system_cell(s, self.up + '../')} | {badge(r['status'])} | {fmt_time(r['t_first_s'])} | {fmt_time(r['t_warm_s'])} | "
                        f"{esc(self.result_date(key, s, r))} | {esc(self.result_versions(key, s, r))} |{extra}\n")
            out += "\n## Problem\n\n"
            tex = self.statement_tex(key, i, name)
            if tex:
                out += "$$" + tex + "$$\n\n"
            out += (f"{esc(asked[0])}\n\n" if asked else "") + (
                "The same problem is given to every system through its own adapter. For each system below, **Input** is what "
                "the benchmark sent (the system's own syntax, as recorded during the run; else the task or problem source the "
                "adapter runs) and **Output** is what came back. A status may hide a wrongly generated input, which is an error "
                "of the benchmark, not of the system.\n\n")
            sources = self.task_sources(key)
            for s in systems:
                r = e[s]
                out += f"## {esc(s)} {badge(r['status'])} {{#{system_anchor(s)}}}\n\n" + self.run_section(key, s, r) + "#### Input\n\n"
                if r.get("input"):
                    out += fence(r["input"].replace(" ⏎ ", "\n")) + "\n"
                else:
                    src = sources.get(s, {}).get(name)
                    if src:
                        out += "*From the task source (the run recorded no input):*\n\n" + fence(src) + "\n"
                    else:
                        out += "*Not recorded in this run (files written before 2026-11-20 have no input column).*\n\n"
                out += "#### Output\n\n"
                if r["result"]:
                    out += fence(r["result"]) + "\n"
                elif r["status"] in ("unavailable",):
                    out += "*No such operation in this system (as wired in its adapter).*\n\n"
                else:
                    out += "*(nothing returned)*\n\n"
                if r["note"]:
                    out += f"*Check: {esc(r['note'])}*\n\n"
                if verification and r.get("verify_input"):
                    out += "#### Self-verification command\n\n" + fence(r["verify_input"]) + "\n"
            pages.append((slug(i, name), out))
        return pages

    def statuses_page(self):
        """Every word a badge can carry on this site, with its meaning and its tone (site-kit SPEC section 5)."""
        out = front("Statuses", 1, aliases=["/statuses/"])
        out += ("Every status a case can have, the same in every bench. A badge always shows its word; the colour and the "
                "border style only repeat it, one tone per word across the site.\n\n"
                "| badge | word | meaning | tone |\n|---|---|---|---|\n")
        for st in STATUSES:
            out += f"| {badge(st)} | `{st}` | {esc(STATUS_HELP[st])} | {BADGE_TONES[st]} |\n"
        out += "\n## Verification phase\n\n| badge | word | meaning | tone |\n|---|---|---|---|\n"
        for st in ("verified_symbolic", "verify_timeout", "verify_unsolved"):
            out += f"| {badge(st)} | `{st}` | {esc(STATUS_HELP[st])} | {BADGE_TONES[st]} |\n"
        out += ("\nA timeout row records, as its first-call time, the time the case had consumed when it was stopped; a case "
                "stopped because its process tree passed the memory limit of the supervisor is an *error* whose note names "
                "the limit. *unavailable* is a property of the adapter as wired, not necessarily of the system: corrections "
                "are welcome.\n")
        out += ("\n## Verification vocabulary\n\n"
                "Historical `verified` includes numeric checks. New runs of B, D, E and I use `verified_numeric` "
                "for numeric checks and reserve `verified` for exact checks. New F and H numeric checks also use "
                "`verified_numeric`. For integration, "
                "`verified_symbolic` means that the answering system simplified the derivative residual to zero in a "
                "separately timed self-check. `verify_timeout` means that phase exceeded its own budget; "
                "`verify_unsolved` means it did not establish zero. Neither makes the answer wrong, and neither is an "
                "answer-phase timeout or unsolved status. Historical files have no self-check data.\n")
        return out

    def docs_index(self):
        out = front("Docs", 9)
        out += ("Reference pages of the site, outside the registry of results.\n\n"
                "- [Statuses](statuses/): the words of the badges.\n"
                "- [Data](data/): every raw file of the site, and how to read them.\n"
                "- [Systems](systems/): the versions measured and the adapters.\n"
                "- [Environment](environment/): the machine of every host and its run identity.\n"
                "- [Hosts](hosts/): the same benches on every host.\n\n"
                f"In the repository: [CONTRIBUTING.md]({BLOB}/CONTRIBUTING.md), [AGENTS.md]({BLOB}/AGENTS.md) (the policy for "
                f"agents and contributors, including the declarations of [`docs/disclosures.tsv`]({BLOB}/docs/disclosures.tsv)), "
                f"[`docs/methodology.md`]({BLOB}/docs/methodology.md), [`docs/benches.md`]({BLOB}/docs/benches.md) and the "
                f"site's generator [`tools/site/sitegen.py`]({BLOB}/tools/site/sitegen.py).\n")
        return out

    def planned_section(self, up, level="##"):
        """The systems planned and not yet measured (docs/planned.tsv), without any number: none is published yet. A system
        of the file that has results is not listed (the file is to be cleaned when its results are published)."""
        measured = set(self.system_names())
        rows = [r for r in self.planned if r["system"] not in measured]
        if not rows:
            return ""
        out = (f"{level} Planned, not yet measured\n\nSystems with an adapter written or to be written, and no published "
               f"result yet: no number is shown for them until a measured run is published ([`docs/planned.tsv`]({BLOB}/docs/planned.tsv)).\n\n"
               "| system | version | benches | adapter | status |\n|---|---|---|---|---|\n")
        for r in rows:
            adapter = f"[`{esc(r['adapter'])}`]({BLOB}/{r['adapter']})" if r["adapter"].startswith("lib/") else esc(r["adapter"])
            status = esc(r["status"]) + (f" ([discussion]({r['link']}))" if r.get("link") else "")
            out += f"| {esc(r['system'])} | {esc(r['version'])} | {esc(r['benches'])} | {adapter} | {status} |\n"
        return out + "\n"

    def systems_page(self):
        out = front("Systems", 3, aliases=["/systems/"])
        out += ("The systems, as pinned by the `Project.toml` and `Manifest.toml` of each environment under "
                f"[`envs/`]({BLOB}/envs). Versions below are those recorded in `results/machine.txt` at run time.\n\n")
        out += "| package | version | recorded |\n|---|---|---|\n"
        for k, (v, d) in sorted(self.versions().items(), key=lambda kv: kv[0].lower()):
            out += f"| {esc(k)} | `{esc(v[:90])}` | {esc(d[:10])} |\n"
        out += "\nThe results of each system on every bench are on its own page: [By system](../../results/systems/).\n"
        out += "\n" + self.planned_section("../../")
        out += "\nThe relation of every contributor to each system is stated on the [Disclosures](../../disclosures/) page.\n"
        out += ("\n## Adapters\n\n`lib/adapters/<system>.jl` give the systems the same small interface "
                "(`OPS`, `EVAL`, `NTERMS`, `NFACTORS`, `UNSOLVED`, `VERSIONS`). Bench E has one task file per system, "
                "`E_suite/tasks_<system>.jl`, written the way that system's user would write it. An operation an adapter "
                "maps to `missing` is reported as *unavailable*.\n")
        return out

    def coi_summary(self):
        """One sentence from docs/disclosures.tsv: who declares a role in a system compared or in a source of problems."""
        by_c = {}
        for r in self.disclosures:
            if r["role"].lower() != "none" and (r["kind"] == "compared system" or r["kind"].startswith("source")):
                by_c.setdefault(r["contributor"], []).append(f"{r['role']} of {r['project']}" + (f" ({r['note']})" if r["note"] else ""))
        if not by_c:
            return "Disclosure: no contributor declares a relation to the systems compared or to the sources of the problems."
        ai = sorted({r["project"] for r in self.disclosures if r["kind"] == "AI assistance"})
        tail = f" AI assistance declared: {', '.join(esc(a) for a in ai)}." if ai else ""
        return "Disclosure: " + "; ".join(f"{esc(c)} is " + esc(", ".join(v[:-1]) + (" and " if len(v) > 1 else "") + v[-1]) for c, v in by_c.items()) + "." + tail

    def conflict_page(self):
        """The conflict of interest page, from docs/disclosures.tsv: every contributor's own declaration, the relation to
        every system present in the results, what limits the bias, how to add a declaration."""
        out = front("Disclosures", 4, aliases=["/conflict-of-interest/"])   # the 0.3 address of the page redirects
        out += (f"{self.coi_summary()}\n\n"
                "Every contributor to these benchmarks declares below their relation to the systems compared and to the "
                f"sources of the problems, in their own rows of [`docs/disclosures.tsv`]({BLOB}/docs/disclosures.tsv) "
                "(a row with no relation is also a declaration); a pull request that touches a task file, an adapter, a "
                f"check or a problem list comes with them ([CONTRIBUTING.md]({BLOB}/CONTRIBUTING.md)).\n\n")
        reviewer_file = self.root / "docs" / "reviewers.md"
        if reviewer_file.exists():
            review = reviewer_file.read_text(encoding="utf-8")
            review = re.sub(r"^# (.*)", r"## \1", review, count=1)
            review = review.replace("(disclosures.tsv)", f"({BLOB}/docs/disclosures.tsv)")
            out += review.rstrip() + "\n\n"
        by_c = {}
        for r in self.disclosures:
            by_c.setdefault((r["contributor"], r["orcid"]), []).append(r)
        for (name, orcid), rows in by_c.items():
            head = f"{esc(name)} ([ORCID {esc(orcid)}](https://orcid.org/{esc(orcid)}))" if orcid else esc(name)
            out += f"## {head}\n\n| project | kind | role | note |\n|---|---|---|---|\n"
            for r in rows:
                if r["kind"] != "AI assistance":
                    out += f"| {esc(r['project'])} | {esc(r['kind'])} | {esc(r['role'])} | {esc(r['note'])} |\n"
            out += "\n"
        if not by_c:
            out += "*No declaration yet.*\n\n"
        out += ("## Use of AI assistants\n\n"
                "Each contributor declares their use of AI assistants: for what, and how the output was reviewed (the tool need "
                "not be named). This matters "
                "here more than elsewhere: an idiom an assistant generated for a system is a possible source of a benchmark-side "
                "error, which is why every case page shows the exact input sent to each system. The measurements themselves "
                "come from the scripts of the repository, never from an assistant.\n\n| contributor | assistant | used for | review and limits |\n|---|---|---|---|\n")
        ai = [r for r in self.disclosures if r["kind"] == "AI assistance"]
        for r in ai:
            out += f"| {esc(r['contributor'])} | {esc(r['project'])} | {esc(r['role'])} | {esc(r['note'])} |\n"
        if not ai:
            out += "| | none declared | | |\n"
        out += "\n"
        contributors = list(dict.fromkeys(r["contributor"] for r in self.disclosures))
        out += ("## Relation of every contributor to every system\n\n"
                "One row per system present in the committed results files, per declared source of problems and per declared "
                "system outside the results (a dependency of a system compared), one column "
                "per contributor to the benchmarks; a cell is the declared role, or *none*.\n\n"
                "| system or source | kind | " + " | ".join(esc(c) for c in contributors) + " |\n|---|---|" + "---|" * len(contributors) + "\n")
        rows = [(n, "Julia package" if kind == "julia" else "other system") for kind, names in self.packages_by_kind().items() for n in names]
        rows += [(r["project"], r["kind"] if r["kind"].startswith("source") else "compared system, not in the results")
                 for r in self.disclosures
                 if (r["kind"].startswith("source") or r["kind"] == "compared system") and r["project"] not in {n for n, _ in rows}]
        for n, kind in dict.fromkeys(rows):
            cells = []
            for c in contributors:
                rel = [r["role"] + (f" ({r['note']})" if r["note"] else "")
                       for r in self.disclosures if r["contributor"] == c and r["project"] == n and r["role"].lower() != "none"]
                cells.append(esc("; ".join(rel)) if rel else "none")
            out += f"| {esc(n)} | {esc(kind)} | " + " | ".join(cells) + " |\n"
        out += ("\n## What limits the bias\n\n"
                "- The inputs are fixed in the repository and every case page shows the exact text sent to each system "
                "next to its answer, so that a task that does not ask a system the way its users would can be seen.\n"
                "- Every answer is checked by a system-neutral test written in plain Julia (numeric evaluation at fixed "
                "points, canonical forms, reduction to zero), never by the system under test.\n"
                "- Benches F, G and H take their problems from third parties (the 12000.org tests, the classical Gröbner systems, the "
                "OpenSymbolicRules rules; see the declarations above for who wrote them).\n"
                "- The raw data, the history of every run and the machine records are published under CC BY 4.0, and CI "
                "checks that the tables are what the scripts produce from the committed results.\n"
                "- Funding, employment or any other interest in a system compared is declared in the same file. The "
                "project is individual and non-commercial.\n\n"
                f"## Reporting\n\nAn idiom unfair to a system, or a check that favours one, is a bug: open an issue or a pull "
                f"request on the [repository]({REPO}) with the idiom that system's users would write.\n")
        return out

    def host_summary(self, host):
        """Key -> value of a host from its machine blocks: fixed keys from the first block, run identity from the last."""
        blocks = self.machines.get(host, [])
        first, last = (blocks[0][1] if blocks else {}), (blocks[-1][1] if blocks else {})
        out = {k: first[k] for k in ("host", "kernel", "cpu", "memory_GiB", "julia", "julia_threads") if k in first}
        for k in ("harness_commit", "harness_dirty", "giac_jl_commit", "osr_commit", "calibration_s", "run_id"):
            if k in last:
                out[k] = last[k]
        calib = [float(kv["calibration_s"]) for _, kv in blocks if kv.get("calibration_s", "").replace(".", "", 1).isdigit()]
        if calib:
            out["calibration_s (min, max over the blocks)"] = f"{min(calib):.4g}, {max(calib):.4g}"
        return out

    def environment_page(self):
        out = front("Environment", 4, aliases=["/environment/"])
        out += ("One section per host (one directory per host under `results/`, the reference host first); the machine comes "
                "from the first block of its `machine.txt`, the run identity (harness commit, submodule commits, calibration) "
                "from the last. [Hosts](../hosts/) compares the results across hosts.\n\n")
        for host in [self.reference] + [h for h in self.hosts if h != self.reference]:
            if host not in self.hosts:
                continue
            blocks = self.machines.get(host, [])
            out += f"## {esc(host)}" + (" (reference)" if host == self.reference else "") + "\n\n| key | value |\n|---|---|\n"
            for k, v in self.host_summary(host).items():
                out += f"| {esc(k)} | `{esc(str(v)[:120])}` |\n"
            out += (f"\nRuns recorded: {len(blocks)} blocks, from {esc(min((d for d, _ in blocks), default=''))} to "
                    f"{esc(max((d for d, _ in blocks), default=''))}.\n\n")
            env = self.root / "results" / host / "environment.txt"
            if env.exists():
                out += f"<details><summary>environment.txt of {esc(host)}</summary>\n\n" + fence(env.read_text(encoding="utf-8").strip()) + "\n</details>\n\n"
        return out

    def hosts_page(self):
        """The same benches on every host: verified and attempted counts side by side."""
        out = front("Hosts", 5, aliases=["/hosts/"])
        hosts = [self.reference] + [h for h in self.hosts if h != self.reference]
        out += (f"One directory per host under `results/`; the published numbers are those of `{esc(self.reference)}` "
                "(`results/REFERENCE`). Other runs have their own directories and environments. Compare results only after "
                "checking the machine, versions, inputs, checks and budgets. Status differences may reflect changes in any "
                "of these as well as benchmark errors or unstable cases. The calibration workload on the "
                "[Environment](../environment/) page gives context; it is not a conversion factor for timings across machines.\n\n")
        out += "| host | cpu | memory GiB | julia | calibration s | last harness commit |\n|---|---|---|---|---|---|\n"
        for h in hosts:
            s = self.host_summary(h)
            out += (f"| `{esc(h)}` | {esc(s.get('cpu', ''))} | {esc(s.get('memory_GiB', ''))} | {esc(s.get('julia', ''))} | "
                    f"{esc(s.get('calibration_s', ''))} | `{esc(str(s.get('harness_commit', ''))[:12])}`"
                    f"{' (dirty)' if str(s.get('harness_dirty', '')) == 'true' else ''} |\n")
        own = [(h, k) for k in self.VERIFIED_BENCHES for h in self.self_check_hosts(k) if k in self.hosts[h]]
        if own:
            out += ("\nBench pages of another host, with the integration self-check the reference host's files do not have: "
                    + ", ".join(f"[`{esc(h)}`, {esc(BENCHES.get(k, (k, ''))[0])}](../../results/{esc(h)}/{k.lower()}/)" for h, k in own) + ".\n")
        out += "\n## Verified and attempted cases per host\n\n"
        out += "| bench | system | " + " | ".join(f"`{esc(h)}`" for h in hosts) + " |\n|---|---|" + "---|" * len(hosts) + "\n"
        pairs = sorted({(b, s) for h in hosts for b, systems in self.hosts[h].items() for s in systems})
        for b, s in pairs:
            cells = []
            for h in hosts:
                rows = self.hosts[h].get(b, {}).get(s)
                if not rows:
                    cells.append("")
                    continue
                ok = [r for r in rows if r["status"] in SOLVED_STATUSES]
                attempted = sum(r["status"] != "unavailable" for r in rows)
                cells.append(f"{len(ok)}/{attempted} verified")
            out += f"| {esc(BENCHES.get(b, (b, ''))[0])} | {self.system_cell(s, '../../')} | " + " | ".join(cells) + " |\n"
        return out

    def history_stamp(self):
        """The stamp of the History page: the latest run in results/history.tsv and the latest of each host (the home
        page's data stamp names the reference host's run only, which made the history look older than it is)."""
        last = {}
        for r in self.history:
            h = r["host"] or self.reference
            last[h] = max(last.get(h, ""), r["date"][:10])
        if not last:
            return self.data_stamp()
        hosts = ", ".join(f"<code>{esc(h)}</code> to {esc(d)}" for h, d in sorted(last.items(), key=lambda kv: (kv[0] != self.reference, kv[0])))
        s = f"History up to the run of {esc(max(last.values()))} ({hosts})"
        if self.results_commit:
            h, d = self.results_commit
            s += f', results commit <a href="{REPO}/commit/{esc(h)}"><code>{esc(h)}</code></a> ({esc(d[:10])})'
        return f'<p class="data-stamp">{s}.</p>'

    def history_page(self):
        out = front("History", 2)
        out += (self.history_stamp() + "\n\n"
                "Every run of every bench and system on every host, from `results/history.tsv` (one row per host, bench, system and run date; "
                "appended by `make_tables.jl`, backfilled from the git history by `tools/history_backfill.py`). "
                "Verified counts are shown below. **2026-11-22 change:** synthesis times now use per-operation "
                "medians and quartiles with a solved-count threshold; earlier runs are comparable on old metrics only. "
                "Historical aggregate timing fields remain in the raw data and are not presented as current metrics. "
                "Hover a chart, or focus it and use the arrow keys, for the values at a date.\n\n")
        if not self.history:
            return out + "*No history yet.*\n"
        benches = [b for b in BENCHES if any(r["bench"] == b for r in self.history)] + \
                  sorted({r["bench"] for r in self.history} - set(BENCHES))
        for b in benches:
            title = BENCHES.get(b, (b, ""))[0]
            rows = [r for r in self.history if r["bench"] == b]
            multi = len({r["host"] for r in rows}) > 1
            series = sorted({(r["system"], r["host"]) for r in rows})
            lab = lambda s, h: history_label(s) + (f" @{h}" if multi and h else "")
            out += f"## {esc(title)}\n\n"
            # a time series needs two runs: a series with one run is listed, not drawn as a lone point (most series had
            # a single run when the host-2 campaign was published, and the page was a wall of one-point charts)
            points = {(s, h): [(r["date"], r["verified"]) for r in rows if r["system"] == s and r["host"] == h] for s, h in series}
            charted = {k: v for k, v in points.items() if len({d[:16] for d, _ in v}) >= 2}
            single = [k for k in series if k not in charted]
            if charted:
                out += viz_chart({lab(s, h): v for (s, h), v in charted.items()}, f"{title}: verified cases per run", "verified")
            if single:
                out += (("One run so far for the other series, so no time series yet:" if charted else
                         "One run so far for every series of this bench, so no time series yet:") +
                        "\n\n| system | host | run | verified / cases |\n|---|---|---|---|\n")
                for s, h in single:
                    r = max((r for r in rows if r["system"] == s and r["host"] == h), key=lambda r: r["date"])
                    out += f"| {self.system_cell(self.history_system(s), '../', history_label(s))} | {esc(h)} | {esc(r['date'][:10])} | {r['verified']} / {r['n']} |\n"
                out += "\n"
            out += ("### Answer statuses by run, for each system\n\nThe statuses of every run of each system, oldest first: the "
                    "\"Answer statuses by system\" chart of the bench page, through time (every verified kind counts as "
                    "verified).\n\n")
            for s, h in series:
                url = self.system_url(self.history_system(s), "../")
                out += (f"#### [{esc(lab(s, h))}]({url})\n\n" if url else f"#### {esc(lab(s, h))}\n\n") + status_history_chart([r for r in rows if r["system"] == s and r["host"] == h])
            out += "<details><summary>runs (the values of the charts)</summary>\n\n| date | host | system | n | verified | wrong | unverified | unsolved | unavailable | error | timeout | source |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n"
            for r in rows:
                out += (f"| {esc(r['date'][:16].replace('T', ' '))} | {esc(r['host'])} | {self.system_cell(self.history_system(r['system']), '../', history_label(r['system']))} | {r['n']} | {r['verified']} | {r['wrong']} | {r['unverified']} | "
                        f"{r['unsolved']} | {r['unavailable']} | {r['error']} | {r['timeout']} | `{esc(r['source'])}` |\n")
            out += "\n</details>\n\n"
        return out

    def data_files(self):
        """The raw files the site republishes: (relative path under static/data, source path)."""
        res = self.root / "results"
        files = [(p.name, p) for p in sorted(res.glob("*.tsv"))] + [(n, res / n) for n in ("summary.md", "REFERENCE") if (res / n).exists()]
        for host in [self.reference] + [h for h in self.hosts if h != self.reference]:
            hostdir = res / host
            files += [(f"{host}/{p.name}", p) for p in sorted(hostdir.glob("*.tsv"))]
            files += [(f"{host}/{n}", hostdir / n) for n in ("machine.txt", "environment.txt") if (hostdir / n).exists()]
        for extra in ("F_integration/sample.tsv", "H_osr/rules.tsv", "G_groebner/inputs.jl", "I_scale/inputs.jl"):
            p = self.root / extra
            if p.exists():
                files.append((extra.replace("/", "_"), p))
        return files

    def write_data(self, static):
        """Copy the raw files under static/data and build data/results.zip; returns the file list with sizes."""
        d = static / "data"
        d.mkdir(parents=True, exist_ok=True)
        out = []
        for name, src in self.data_files():
            (d / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, d / name)
            out.append((name, src.stat().st_size))
        with zipfile.ZipFile(d / "results.zip", "w", zipfile.ZIP_DEFLATED) as z:
            for name, src in self.data_files():            # fixed dates: two builds of one commit give the same archive
                info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                z.writestr(info, src.read_bytes())
        return out

    def data_page(self, files):
        out = front("Data", 2, aliases=["/data/"])
        out += (self.data_stamp() + "\n\n"
                "Every number of this site comes from these files, republished as they are in the repository: one directory "
                "per host with one TSV per bench and system (columns `bench, system, idx, case, op, status, t_first_s, "
                "t_warm_s, result, note`, then `input` in the runs from 2026-11-20, then `t_wall_s, t_repeats_s, load_avg, run`; "
                "new files append `verify_status, verify_time_s, verify_input, recorded_at_utc`; the last column records "
                "when the complete case result was written, after verification. Older files lack per-case timestamps; "
                "matching machine records can give the worker's start time in local time instead. "
                "Input, output, notes and the verification command "
                "are full text using TSV backslash escapes. Historical input, output and notes may be truncated. "
                "Times are in seconds; the remaining files include machine and environment records, "
                "the history of the runs on every host, the summary "
                "and the fixed inputs. Each bench page offers the complete case table as CSV, XLSX and ODS "
                "(`data/HOST/BENCH`); the table's CSV button additionally exports the filtered and sorted view. "
                "Spreadsheet statuses are coloured and link to their answers.\n\n"
                "- [results.zip](../../data/results.zip): everything below in one archive.\n")
        for name, size in files:
            out += f"- [{esc(name)}](../../data/{name}) ({size // 1024 + 1} kB)\n"
        out += ("\n## Reading them\n\n```python\nimport pandas as pd\n"
                f"df = pd.read_csv('{self.base_url}data/{self.reference}/E_suite_giac.tsv', sep='\\t')\n"
                "df[df.status.isin(['verified', 'verified_numeric'])].t_warm_s.describe()\n```\n\n"
                "```julia\nusing CSV, DataFrames\n"
                f"df = CSV.read(download(\"{self.base_url}data/history.tsv\"), DataFrame)\n```\n")
        out += f"\nLicence of the data: CC BY 4.0 (cite the repository and the run date). Source files: [`results/`]({BLOB}/results).\n"
        return out

    def site_kit_tag(self):
        """The site-kit tag the site pins (site/go.mod), or ''."""
        p = self.root / "site" / "go.mod"
        m = re.search(r"github\.com/s-celles/site-kit (v[0-9][^\s]*)", p.read_text(encoding="utf-8")) if p.exists() else None
        return m.group(1) if m else ""

    def methodology(self):
        out = front("Methodology", 3, aliases=["/workflow/"])
        out += "## Pipeline\n\n" + WORKFLOW.strip() + "\n\n"
        out += ("## What a result means\n\n"
                "Historical `verified` results passed the check described below; this includes numeric checks and is not "
                "a proof. The new vocabulary distinguishes `verified_numeric` from `verified_symbolic`; `verified` is "
                "reserved for exact or symbolic checks in new runs. A symbolic self-check is performed by the answering "
                "system, not an independent proof. For F and H, `verified_symbolic` in 4.2 s means that the system "
                "simplified `diff(F, x) - f` to zero in a separate 4.2-second verification phase after producing its "
                "antiderivative F of f. Verification time is not answer time. Integration self-check statuses and timings "
                "are absent from the historical results. A failed or timed-out self-check does not make an answer "
                "wrong. An unsolved or wrong case may instead hide a benchmark error; each case page shows the input next "
                "to the output. See [Statuses](../docs/statuses/).\n\n"
                "## Checks of the expected values\n\n"
                "These describe the current checks, including their limits.\n\n"
                "- A: string equality with `giac_eval` for each dispatch level. Agreement with the reference call does not "
                "independently prove its mathematical answer.\n"
                "- A interface paths: four fixed expansions checked numerically at three points; this cannot prove "
                "equality or that an answer is expanded. Prebuilt-object, text, persistent-process and new-process "
                "calls are reported separately; each includes the operation, conversions and input logging. "
                "The persistent process starts on the first call and is reused for warm calls; new-process calls include "
                "startup each time. FriCAS normalises polynomial arithmetic during parsing. These are call latencies, "
                "not isolated FFI overheads. Repeated calls use the same input, so caches and adapter-specific "
                "cache-clearing policies may affect warm timings. The default case budget is 120 seconds "
                "(`BENCH_TIMEOUT_A_INTERFACES`). Some systems normalise an object while constructing it before the "
                "object-path timer; text-path calls include construction.\n"
                "- B: numeric comparison at fixed points; expand and factor also require term or factor counts, integrate "
                "uses finite differences, and simplify compares numeric values without a length bound in new runs. Historical "
                "results used a length bound. Sampling and form requirements can "
                "misclassify valid equivalent answers.\n"
                "- C: factors multiply to the input and are tested prime by Primes.jl and Giac. This relies on those "
                "primality implementations.\n"
                "- D: fixed-point value, solution, factor-count, series and list checks as appropriate. Finite samples and "
                "form requirements do not establish general correctness or completeness.\n"
                "- E: per-problem numeric values, substitutions, residuals, counts or form checks. Finite sampling and "
                "expected-form requirements can miss errors or reject equivalent answers. Boolean tasks compare the returned "
                "boolean with the expected value; they do not independently check a proof certificate. The new identity differences "
                "require an explicit zero and a high-precision evaluation; nonzero controls are compared to directed MPFR "
                "reference intervals. Exact integer and rational outputs are evaluated in Julia at 256 bits. For other "
                "expressions, the Giac and SymPy adapters request 80 digits; other E adapters report unverified. "
                "Near-zero residuals that are not "
                "reduced to zero remain unsolved.\n"
                "- F and H: tier 1 compares central differences of the system's own numeric evaluation of F with f "
                "at six candidate real points (0.21, 0.31, 0.43, 0.57, 0.71, 0.83), with step 1e-5 in Float64. "
                "It requires at least four usable points, rejects non-finite or non-real integrand values at the "
                "stencil, and uses tolerance `2e-4 * max(abs(f), 1) + 1e-7`. Since 2026-12-31, an integrand with fewer than "
                "four usable points there is also compared at four real points beyond 1 and six complex points; an answer that "
                "disagrees at one of those is unverified rather than wrong. The check also covers 0.57 + 0.125i when a "
                "conservative local syntax and Float64 screen accepts supported arithmetic, powers, elementary functions, "
                "logarithms and roots after checking for poles and principal branch cuts at the stencil. This is not a "
                "rigorous branch certificate and omits other locally analytic functions. Real- and imaginary-direction "
                "differences must agree within `2e-4 * max(abs(d_real), abs(d_imag), 1) + 1e-7` at the complex "
                "point; a non-holomorphic or branch-discontinuous answer is "
                "unverified rather than wrong. Unavailable evaluations are unverified; finite samples do not prove "
                "an identity or settle branches globally. F cases whose "
                "reference says unintegrable remain unsolved when returned unevaluated. Historical files used "
                "three real points, sometimes only the real part, and the historical `verified` status. H also "
                "compares eligible Lean-certified antiderivatives up to a constant at sampled real points; its result "
                "is recorded independently in the note. Tier 2 asks the same system for "
                "`simplify(diff(F, x) - f) == 0`, following [Xcas chkint.cas](https://github.com/JuliaGiac/giac/blob/99439bb/check/chkint.cas). "
                "The supervisor runs it in a separate process with a 60-second default budget after numeric checking; "
                "its command, status and time are separate from answer times. Use `BENCH_VERIFY_INTEGRALS=0` to "
                "disable it or `BENCH_VERIFY_TIMEOUT` to change its budget. Failure to establish zero does not make "
                "the numeric answer wrong.\n"
                "- G: the printed basis is parsed, canonicalised and checked reduced; every input is reduced modulo the "
                "basis (for rational inputs, modulo a prime), and digests are compared across systems. This does not "
                "prove that each basis element belongs to the input ideal; agreement mitigates but does not remove the "
                "limitation, and the check does not independently test all S-polynomials. New G records include "
                "the common check's wall time separately from the answer time; this includes compilation and remains "
                "subject to the case watchdog. GrobX also records its Python process peak RSS, including startup; "
                "it is not a standalone engine-memory measure.\n"
                "- I: term counts and numerical evaluations appropriate to each operation, at fixed points. Sampling "
                "and counts cannot prove full equivalence.\n"
                "- J: substitute every reported real solution at 256-bit precision; approximate all complex roots of "
                "the elimination polynomial independently, lift and substitute them at the same precision; check the "
                "lifting map and exact polynomial identities. The numerical root method covers squarefree polynomials "
                "of degree at most 96 with up to 1000 iterations. Failure to converge is unverified. The check has a "
                "separate 60-second default budget; an interrupted check retains the answer and its calculation time. These checks are "
                "not a root-isolation certificate and do not prove the real solution list complete or establish equality of ideals.\n\n"
                "## Metrics\n\n"
                "The synthesis reports solved counts and fractions by operation, with the median and first and "
                "third quartiles of solved times. The median is the 50th percentile; Q1 and Q3 are the 25th and 75th "
                "percentiles, computed by linear interpolation between ordered observations. `T_cap` is the per-case time "
                "limit. A timeout is right-censored at that limit: it is counted as attempted but excluded from solved "
                "times, not treated as a measured time equal to the cap. Unavailable operations are not attempted; other "
                "non-solved outcomes count as attempted. Show a median and quartiles only when at least half of attempted "
                "cases are solved and every solved case has a finite time; otherwise show the solved count and explain the omission. Zero attempts have no median "
                "or fraction. Never combine heterogeneous operations in a single median. Historical verified statuses include "
                "numeric checks.\n\n"
                "## This site\n\n"
                f"Generated from the results files on every build by `tools/site/sitegen.py`, built with Hugo, Hextra and the "
                f"site-kit module, which this site pins at `{esc(self.site_kit_tag() or 'unknown')}` (`site/go.mod`, "
                f"`site-kit.json`); CI checks the build against site-kit's SPEC and builds it twice to check that two builds "
                f"of one commit are identical. The tables use this site's own script (per-column filters, multi-key sorting, "
                f"CSV export) in place of site-kit's.\n\n---\n\n")
        parts = []
        for rel in ("docs/methodology.md", "docs/benches.md"):
            p = self.root / rel
            if not p.exists():
                continue
            body = re.sub(r"^# .*\n", "", p.read_text(encoding="utf-8"), count=1)
            body = re.sub(r"\]\((?!https?://|#)([^)]+)\)", lambda m: f"]({BLOB}/docs/{m.group(1)})", body)
            parts.append(f"From [`{rel}`]({BLOB}/{rel}).\n\n" + body)
        return out + "\n\n---\n\n".join(parts)

    def llms(self):
        base = self.base_url
        pages = [("Results", "results/"), ("History", "history/"), ("Methodology", "methodology/"), ("Disclosures", "disclosures/"),
                 ("Statuses", "docs/statuses/"), ("Data", "docs/data/"), ("Systems", "docs/systems/"),
                 ("Environment", "docs/environment/"), ("Hosts", "docs/hosts/")]
        return (f"# Computer algebra system benchmarks\n\n> Reproducible, verified and dated benchmarks of computer algebra "
                f"systems, {self.systems_sentence()}.\n\nDisclaimer. {DISCLAIMER}\n\nProvenance. {PROVENANCE}\n\n"
                f"{self.coi_summary()} Every contributor's declaration: {base}disclosures/\n\n"
                f"Data from the run of {self.last_date()[:10] or 'n/a'} on the host {self.reference}.\n\n## Benches\n\n"
                + "\n".join(f"- [{t}]({base}results/{k.lower()}/): {d}" for k, (t, d) in BENCHES.items() if k in self.results)
                + "\n\n## Pages\n\n" + "\n".join(f"- [{t}]({base}{u})" for t, u in pages)
                + f"\n\n## Elsewhere\n\n- [Every case, every system, as text]({base}llms-full.txt)\n- [Raw data]({base}data/results.zip)"
                f"\n- Consumes OpenSymbolicRules (OSR): {OSR}\n- Repository: {REPO}\n")

    def llms_full(self):
        """llms.txt, then the registry as text: one line per case with every system's status and time."""
        out = [self.llms(), "\n# Every case\n"]
        for key in self.results:
            title, desc = BENCHES.get(key, (key, ""))
            names = sorted(self.results[key])
            out.append(f"\n## {title}\n\n{desc}\nSystems: {', '.join(names)}.\n")
            for i, e in sorted(self.by_case(key).items()):
                cells = []
                for sname in names:
                    r = e.get(sname)
                    if r is None:
                        continue
                    t = fmt_time(etime(r)) if r["status"] in SOLVED_STATUSES | {"wrong", "unverified", "unsolved"} else ""
                    cells.append(f"{sname} {r['status']}" + (f" {t}" if t else ""))
                out.append(f"- {i}. {e['case']} [{e['op']}]: " + "; ".join(cells))
        return "\n".join(out) + "\n"


def read_citation(path):
    """The fields of CITATION.cff the site shows: title, authors [(given, family, orcid)], url, repository-code,
    licenses. A small reader of the flat layout of that file, so that the site has no second copy of its metadata."""
    out = {"title": "", "authors": [], "url": "", "repository-code": "", "license": []}
    if not path.exists():
        return out
    section, author = None, None
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.rstrip()
        if not line or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        key, _, val = line.strip().partition(":")
        val = val.strip().strip('"')
        if indent == 0:
            section, author = key, None
            if key in ("title", "url", "repository-code") and val:
                out[key] = val
            elif key == "license" and val:
                out["license"] = [val]
        elif section == "license" and line.strip().startswith("- "):
            out["license"].append(line.strip()[2:].strip())
        elif section == "authors":
            if line.strip().startswith("- "):
                author = {}
                out["authors"].append(author)
                key, _, val = line.strip()[2:].partition(":")
                val = val.strip().strip('"')
            if author is not None and key:
                author[key] = val
    return out


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def check_home(site, home):
    """Every number displayed on the home page against the data it claims to summarise, and the site-kit limit of
    four tiles; raises ValueError."""
    tiles = re.findall(r'<a class="sk-stat" href="[^"]*"><strong>([^<]*)</strong><span>([^<]*)</span></a>', home)
    stat = lambda label: int(next(v for v, l in tiles if l == label))
    m = re.search(r"<strong>(\d+)</strong><span>systems: (\d+) Julia packages?, (\d+) others?</span>", home)
    ncb = site.ncases_by_bench()
    shown = {m2.group(1): int(m2.group(2)) for m2 in re.finditer(r"^\| \[([^\]]+)\]\(results/[^)]+\) \| (\d+) \|", home, re.M)}
    pk = site.packages_by_kind()
    problems = [
        (len(tiles) <= 4, f"{len(tiles)} stat tiles, site-kit allows four"),
        (stat("cases") == sum(ncb.values()), f"cases tile {stat('cases')} != sum of benches {sum(ncb.values())}"),
        (sum(shown.values()) == stat("cases"), f"cases column sums to {sum(shown.values())}, tile says {stat('cases')}"),
        (len(shown) == len(site.results) == stat("benches"), "benches tile and table disagree with the results loaded"),
        (m is not None and int(m.group(2)) == len(pk["julia"]) and int(m.group(3)) == len(pk["external"])
         and int(m.group(1)) == len(pk["julia"]) + len(pk["external"]), "the systems tile disagrees with the systems of the results"),
        (len(pk["julia"]) + len(pk["external"]) == len(site.packages()), "a system is counted in two kinds"),
        (all(n in home for n in pk["julia"] + pk["external"] if n != "SageMath"), "a system of the results is not named"),
    ]
    bad = [msg for ok, msg in problems if not ok]
    if bad:
        raise ValueError("home page inconsistent with the results: " + "; ".join(bad))


def generate(root, out):
    site = Site(root)
    c, s = pathlib.Path(out) / "content", pathlib.Path(out) / "static"
    home = site.home()
    check_home(site, home)
    write(c / "_index.md", home)
    write(c / "results" / "_index.md", site.results_index())
    write(c / "results" / "synthesis" / "_index.md", site.synthesis_page())
    write(c / "results" / "systems" / "_index.md", site.systems_index())
    for w, system in enumerate(site.system_names(), 1):
        write(c / "results" / "systems" / system_slug(system) / "_index.md", site.system_page(system, w))
    for w, key in enumerate(site.results, 2):
        write(c / "results" / key.lower() / "_index.md", site.bench_page(key, w))
        site.spreadsheet(key, s / "data" / site.reference / f"{key}.xlsx")
        for d, text in site.case_pages(key):
            write(c / "results" / key.lower() / d / "_index.md", text)
    for host in [h for h in site.hosts if h != site.reference]:
        keys = [k for k in site.VERIFIED_BENCHES if host in site.self_check_hosts(k)]
        if not keys:
            continue
        view = site.host_view(host)
        write(c / "results" / host / "_index.md", site.host_index(host, keys))
        for w, key in enumerate(keys, 1):
            write(c / "results" / host / key.lower() / "_index.md", view.bench_page(key, w))
            view.spreadsheet(key, s / "data" / host / f"{key}.xlsx")
            for d, text in view.case_pages(key):
                write(c / "results" / host / key.lower() / d / "_index.md", text)
    if "J_rur" not in site.results and (site.root / "J_rur" / "problems.jl").exists():
        write(c / "results" / "j_rur" / "_index.md", front("J. Rational univariate representations", 20) +
              "No results have been committed for this bench yet. See [Methodology](../../methodology/) "
              "for the inputs, verification method and its limits.\n")
    if "A_interfaces" not in site.results and (site.root / "A_interfaces" / "problems.jl").exists():
        write(c / "results" / "a_interfaces" / "_index.md", front("A. Interface paths", 19) +
              "No results have been committed for this bench yet. See [Methodology](../../methodology/) "
              "for the inputs, verification method and its limits.\n")
    write(c / "history" / "_index.md", site.history_page())
    write(c / "methodology" / "_index.md", site.methodology())
    write(c / "disclosures" / "_index.md", site.conflict_page())
    write(c / "docs" / "_index.md", site.docs_index())
    write(c / "docs" / "statuses" / "_index.md", site.statuses_page())
    files = site.write_data(s)
    write(c / "docs" / "data" / "_index.md", site.data_page(files))
    write(c / "docs" / "systems" / "_index.md", site.systems_page())
    write(c / "docs" / "environment" / "_index.md", site.environment_page())
    write(c / "docs" / "hosts" / "_index.md", site.hosts_page())
    write(s / "llms.txt", site.llms())
    write(s / "llms-full.txt", site.llms_full())
    return site


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--root", default=".")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    site = generate(a.root, a.out)
    print(f"site content: {a.out}/content ({len(site.results)} benches, {site.ncases()} cases)")


if __name__ == "__main__":
    main()
