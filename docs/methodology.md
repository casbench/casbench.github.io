# Methodology

How a run is made and checked; the benches themselves are described in [benches.md](benches.md).

## Running the benches

Clone with `git clone --recurse-submodules` (or run `git submodule update
--init` once): the Giac environments point at `Giac.jl/` by path
(`../../Giac.jl`), so that the exact commit measured is part of the pin.

```sh
nix run .#bench            # every bench, then the tables
nix run .#bench -- A C     # a subset
```

Without Nix: `julia --startup-file=no run_all.jl` with Julia 1.13, a Python 3
interpreter that can `import sympy` (set `JULIA_PYTHONCALL_EXE` to it and
`JULIA_CONDAPKG_BACKEND=Null`, otherwise CondaPkg installs its own), and
network access for `Pkg.instantiate`.

Bela (`bela`) needs a Python with the package `sympy-bela` (0.1.8, pinned
in `flake.nix`): install it in the interpreter used for SymPy,
or name another one, for instance of a virtual environment with a local
build, in `BENCH_BELA_PYTHON`. Each system runs in its own process, and only
Bela's sets `BELA_AUTO=1`, which makes `import sympy` give Bela, so SymPy is
measured as before.

Every bench/system pair runs in its own Julia process with one thread, from
its own environment under `envs/`, under `lib/supervise.jl`, which enforces a
per-case time limit (`BENCH_TIMEOUT_<bench>`, read by `run_all.jl`; defaults B 120 s, C 600 s, D 120 s, E 60 s,
F 30 s, G and J 300 s, H 30 s, I 300 s; J uses `BENCH_TIMEOUT_G`) and restarts the
worker at the next case after a timeout or a crash. The subprocess adapters (FriCAS, Maxima, Macaulay2) also run
their system under `timeout`, a safety net for a worker that dies; that limit is 10 s above the case budget, so the
supervisor always stops a case first and records it as a timeout. Choose a new `BENCH_HOST` for a new run: existing result files are never
replaced. `BENCH_RESUME=1` can resume a file only when its header matches the
current format; a legacy file must remain untouched. Results are appended to
`results/<host>/<bench>_<system>.tsv` (one line per case: status, first-call
time, warm time, textual result, note, input, wall time, repeated times, load
average, run id), one directory per host (`BENCH_HOST`, else the hostname);
`results/REFERENCE` names the host whose numbers are published, and
`make_tables.jl` turns that host's files into `tables/*.tex`,
`figures/E_times.tex`, the per-system history charts
`figures/<bench>_<system>_history.tex` (stacked shares of answer statuses
through time at a fixed 100% height, from `results/history.tsv`; a system with
a single run has no chart) and
`results/summary.md`. A run on another machine
lands in its own directory and the site compares the hosts.

The optional `A-interfaces` pass extends bench A without replacing its historic
Giac-specific records. It compares the same four expansion inputs through
prebuilt objects, text, persistent subprocesses, and newly started processes,
where each path is available. Its check compares the result numerically with
the input at three fixed points; this is not a proof of equivalence or a check
that the answer is fully expanded. Recordings include the symbolic operation,
conversions and input logging. Persistent subprocess startup is included in
the first call; subsequent warm calls reuse the process. A new-process call
includes startup every time. FriCAS expands polynomial arithmetic as it parses
the input. Repeats use the same expression, so caches and adapter-specific
cache-clearing policies may affect warm timings. Default per-case time limit:
`BENCH_TIMEOUT_A_INTERFACES` (120 s). Different
paths and operations are summarised separately, with verified counts.
Object construction happens before its call is timed and may itself normalise
the expression; text-path calls include construction.

## Run identity and noise

A run must be identifiable. `run_all.jl` refuses to start from a working
tree with uncommitted changes outside `results/` (set `BENCH_ALLOW_DIRTY=1`
to run anyway: the run id then ends in `-dirty`). Every block of
`results/<host>/machine.txt` records the run id (`<date>_<host>`), the
commit of the harness, whether the tree was dirty, the commits of the
`Giac.jl` and `osr/Integration` submodules, the load average and the time of
a calibration workload (two hundred million square roots in plain Julia, the
minimum of three runs, `calibration_s`): a scale to compare machines and a
detector of a perturbed run. Every record carries the run id (`run`), the
harness's own wall time of the minimum-duration measured call (`t_wall_s`, the same
meaning for every system, process start-up included for a system run as one
process per case; `t_warm_s` is the system's own time for those), every
repeated time behind the minimum (`t_repeats_s`), and the 1-minute load
average just before the case (`load_avg`). Files written before 2026-11-20
have ten or eleven columns and no run identity.

New records append `recorded_at_utc`, the UTC time when the complete case
record is written, after any verification. It is not part of the measured
answer time. Earlier records do not have a per-case timestamp: where the
bench, system and run id match a machine block, the site reports that worker's
start time in the machine's local time instead. A run can span days, so this
start is not presented as the exact case time. If there is no matching block,
the date is reported as unavailable. Historical files are left unchanged.

The reference run and a later campaign may use different machines and
software. Keep their results in separate host directories and report each
run's recorded environment. Differences in status can also reflect changed
inputs, checks, versions or budgets. The calibration workload is a context
and noise indicator; it is not a conversion factor that makes timings from
different CPUs or workloads directly comparable.
Since 2026-11-20 every row also carries an `input` column: what the adapter
sent to the system during the case, in that system's syntax (the strings
evaluated by Giac, the text given to SymPy, the scripts of Maxima, FriCAS,
Sage and Macaulay2; for the Julia-side task files, the arguments). Historical
files truncate the input to 2,000 characters and the output to 200. New
18-column files preserve input, output and check notes in full, using TSV
backslash escapes for backslashes, newlines and tabs. The input is there so that a status can be
checked against the actual command: an unsolved or wrong case may be a command the benchmark
generated wrongly, not a limit of the system.
A case index can appear twice in a file when the supervisor restarted a
worker on it (its timeout record, then the restarted worker's record);
`tools/dedupe_results.py` keeps the last row and CI would show the
difference. `results/history.tsv` keeps one summary row per bench, system and run date
(appended by `make_tables.jl`; `tools/history_backfill.py` rebuilds the past
rows from the git history), from which the site draws its time series.
`results/machine.txt` and `results/environment.txt` record the host, the
Julia and package versions, `versioninfo(verbose=true)`, `lscpu` and the
flake and nixpkgs revisions. To rerun one problem of a suite:
`BENCH_STOP=<idx> julia --project=envs/<system> lib/worker.jl E_suite <system> out.tsv <idx> progress`.

The status vocabulary is the same in every bench: historical `verified` includes
numeric checks; new numeric checks use `verified_numeric` and `verified` is
reserved for exact checks. `wrong` means the check failed, `unverified` (returned, but the check
could not evaluate it), `unsolved` (returned unevaluated or incomplete, or
the system declared that it cannot), `unavailable` (no operation of that kind
in the system, as wired in `lib/adapters/<system>.jl`), `error`, `timeout`.

## Gröbner hard tier and rational parametrizations

The G base tier remains 32 cases. Run `julia run_all.jl G-hard` separately
for cyclic8, cyclic9, katsura10, eco11 and eco12 over Q. Each hard case has
its own supervisor budget: 600 s except cyclic9, which has 3600 s and is a
long-run case. Results are written to separate files. For an interrupted hard
case, the supervisor retains the last checkpointed command or the Julia
arguments if execution had not reached the adapter command. Checkpoint I/O is
excluded from recorded answer times. The parsed, canonical,
reduced basis is checked by reducing the inputs to zero and comparing digests
across systems. This does not establish that every basis element belongs to
the input ideal; matching digests are corroboration, not a proof.

GrobX is driven from a pinned GPL-3.0-only Python wheel, in one thread with a
fixed seed, using the same systems and fields. Rational coefficients in finite
fields are reduced modulo the field prime before the msolve-format instance is
sent. The answering engine's own optional checker is disabled for the timed
call; the common checker above runs afterwards. GrobX's note includes the
peak resident memory of its Python process, including interpreter and imports;
it is not the memory allocated by the engine alone. Base and hard cases use
the same supervisor budgets as the other systems. Historic data are unchanged.
For new G records, `check_wall_s` records elapsed wall time inside the common
Julia checker, including parsing, reduction and any compilation, separately
from answer timings. The existing per-case watchdog still applies while the
check runs; an interrupted check need not yield a check-time record.

J asks for an RUR and real solution isolation on fixed G systems. Its check
substitutes each reported real solution in every input polynomial using
256-bit BigFloat arithmetic, verifies the lifting coordinates, and checks
exact polynomial divisibility of the rational lifting map by the elimination
polynomial, with seeded pseudorandom evaluations of the identity. Separately,
a deterministic Aberth iteration approximates every root of the elimination
polynomial; each complex root is lifted and substituted into every input at
256-bit precision. This numerical method is restricted to squarefree
polynomials of degree at most 96 and 1000 iterations. Root residuals must be
at most `2^-130` times the coefficient-based scale, and roots must be separated
by more than `2^-100` times their magnitude scale. Lifted solution residuals
must be at most `2^-70` times the sum-of-terms scale. Apparent real roots have
imaginary part at most `2^-70` times their magnitude scale; each reported real
solution must match a distinct apparent real root within `2^-50` times its
magnitude scale. These numerical thresholds do not provide a root-isolation
certificate or prove that the reported real list is complete. Nonconvergence,
unsupported separating forms and mismatched apparent real-solution counts are unverified;
Sage/Singular reports non-shape-position systems as unsolved. The J check
has the separate numeric-verification budget (`BENCH_NUMERIC_VERIFY_TIMEOUT`,
60 s by default); if interrupted, the computed answer is retained as
`unverified` and its recorded calculation time remains separate. See the J description in
[Benches](benches.md) for the cases and implementation limits.

## Integration verification

Since 2026-12-05 the check runs at two sets of parameter values (feedback of
Arno Gourdol). The second set has the same values as the first, each
parameter keeping its sign, with their order reversed among the parameters
of one sign (`reversed_params` in `lib/integration_check.jl`): every relation
`a > b` of the first set is `a < b` in the second, so that an answer right
on one side of a relation only (bench F case 485, a branch of a complex
square root) fails one of the two. Signs are kept because some systems are
told the sign of each parameter (`assume(a > 0)` for Maxima and Sage). In
bench H the second set must satisfy the rule's conditions (else, with the
integer values kept; else the rule has none, and its note says so). An
answer is `verified_numeric` only if it verifies at both sets, or at the
first when the second has fewer than four usable points (the note says so);
it is `wrong` if it fails at either, with a note naming the set. The complex
point is checked at the first set only. When Maxima asked about the
parameters, its answer is conditioned on the first set (the oracle answers
with its values) and the second set is not applied (the note says so).

The fixed values must be no degenerate point of a problem. F case 99 had `k = 2`
and `n = 1.5`, where the angle `(1-2*k)*Pi/n` is `-2*Pi`, the quadratic in the
integrand has a double root, and every general formula, the source's included, divides by 0:
no system could win it. Since 2027-01-01 that row has `k = 1` in the
first set (`ROW_VALUES` in `F_integration/problems.jl`), for every system; results
recorded before are for the old value. `test/degenerate_values.jl` checks that no
other row has a trigonometric function of parameters at a multiple of `Pi/2`, or an
expression in parameters that vanishes.

Some rules of bench H hold under an equation between their parameters: `m = n - 1`
for `x^m*(a+b*x^n)^p`. Until 2027-01-01 a system got the integrand without a word of the condition, which is
another integral, often without a closed form. Now the equation is solved for
one parameter, which is replaced in the integrand, in the certified
replacement, and in the values of both sets (`H_osr/equalities.jl`; the 28
integrands are in `H_osr/equalities.tsv`). The parameter is chosen by a fixed rule: of those
in the integrand in which the equation is linear, one in the exponent of a power, if there is one; of these, one that leaves the
integrand with the fewest leaves; of these, the one that the rule's own replacement has the
least often; of these, the first in the alphabet. No system and no result enters the
choice. Results of these 28 rows recorded before are answers to the old
integrands.

A formula for a symbolic exponent often has no value at a negative integer
(`hyper([1, m+1], [m+2], z)` at `m = -2`), and the value sets of bench H had
no other negative exponents, so a rule for `m < -1` was tried at `m = -2`
alone. Since 2027-01-01 an answer that has no value at any real point of the
first set, where the integrand has values, is checked with each negative
integer exponent moved up by 1/2 (`general_values` in `H_osr/problems.jl`),
if the rule's conditions admit that. The note says so. An answer that has
values at the first set is never checked this way.

F cases 607 to 609 have undefined functions `f(x)` and `g(x)` and their
derivatives, one of a symbolic order `m`. Until 2027-01-01 every system got an error of the
harness. Now SymPy, Bela, Maxima, FriCAS, Giac, and the Sage interfaces get them as undefined functions of
their own language; the symbolic order goes to SymPy, Bela, and Maxima only, since the
others have no such derivative. The adapters without a
translation report `unsupported function`. A negative order
`Derivative(-2)(f)(x)` names an antiderivative: the lowest one in
the integrand becomes the undefined function. The check puts two concrete smooth functions in for
`f` and for `g` (`STAND_INS` in `lib/mapleish.jl`), other ones in the second set of parameter values,
where `m` is 3 and not 2. An answer is verified only if it verifies with both
choices: with one alone it stays `unverified`.

For F and H, six fixed real candidate points in (0, 1) are evaluated at
Float64 precision. The central difference uses `h = 1e-5`; the integrand must
be finite and real at the point and both neighboring points, and at least
four points must be usable. The tolerance is `2e-4 * max(abs(f), 1) + 1e-7`.
An integrand with fewer than four usable points there (`sqrt(x-2)` has none)
is also compared at 1.3, 1.7, 2.3 and 3.1 and at six complex points in both
half planes (`FEXTRA` in `lib/integration_check.jl`), away from its poles and
branch cuts. A point there counts only if the derivative also agrees within
1 % of the integrand's value, which matters where that is small. The answer is
verified if at least four points agree and none disagrees. A disagreement at
one of these further points leaves it `unverified`, not `wrong`: an answer may
hold on the real axis only, or for the `x` at which a system's questions were
answered. Results recorded before 2026-12-31 have no such points. A point at
which the answer has no value (an infinity, or an expression left symbolic) is
not usable; before that date it could end the whole check.
An answer whose large terms cancel can have no correct digit in Float64: the
terms of a written out antiderivative of `x^100*GAMMA(3,a*x)` (F case 625) are near
1e140, and its derivative is 1e-68 to 1e-8. Since 2027-01-01 such an answer is not
called wrong. Where the difference quotient does not match, or the integrand is
too small for the tolerance to tell, the quotient is computed again with more
digits and a step of 1e-8 by the answering system, at exact rational points, if its adapter can do
that (SymPy, Bela, and Sage, `EVAL_DERIVATIVE`), and that value decides. For the other
systems a mismatch is `wrong` if the values resolve it: their rounding, 15
digits, and the difference between the quotients to the left and to the right are
at most a tenth of it. If fewer than half of the mismatches are
resolved, the answer is `unverified`, never verified. At three points at least the derivative must
also agree within 1 % of the integrand's value; before, the answer 0 was
verified where the integrand is below the tolerance (two stored results of F case
625: Compute Engine and Sage's SymPy, both with the derivative 0). SymPy and Bela
get all values of a point in one substitution and not one after the other, which
took Bela 13 s a point in F case 191, for 0.03 s.
The same comparison includes `0.57 + 0.125im` when a conservative local
analyticity screen accepts the integrand with the case's fixed parameters.
It handles arithmetic, integer and principal powers, elementary entire
functions, tangent, hyperbolic tangent, logarithm and square root. At the
sample and its four real- and imaginary-direction neighbours it checks denominators and
branch arguments in Float64, rejecting poles, points near the principal
negative-real cut, non-finite values and unsupported operations. This is not
a rigorous branch certificate; it omits other locally analytic functions.
The chosen point, or its omission, is recorded in the task. At an accepted
complex point, the answer is differentiated in both the real and imaginary
directions. They must agree within `2e-4 * max(abs(d_real), abs(d_imag), 1) + 1e-7`.
If they disagree, the answer is `unverified`: a real-domain expression such as `log(abs(x))` can pass the real check without
being holomorphic. Only a mutually consistent complex derivative that differs
from the integrand is marked `wrong`. Samples and domain checks cannot prove a
global identity or settle branches. H also compares
eligible Lean-certified antiderivatives up to a constant at sampled points.
Numeric evaluation has a separate 60-second supervisor budget, configurable
with `BENCH_NUMERIC_VERIFY_TIMEOUT`. If it is interrupted after an external
system has returned an answer, that answer is retained as `unverified`.

Under the supervisor, symbolic self-verification runs by default after a
numerically verified answer in a separate process, with a 60-second budget.
Set `BENCH_VERIFY_INTEGRALS=0` to disable it and `BENCH_VERIFY_TIMEOUT` to
change the budget. Direct calls to `lib/worker.jl` leave the phase disabled.
The command simplifies `diff(F, x) - f` in the answering system, following
[Xcas chkint.cas](https://github.com/JuliaGiac/giac/blob/99439bb/check/chkint.cas).
The answer times exclude this phase. `verify_status`, `verify_time_s`, and
`verify_input` are appended to new TSV records; input, output, notes and the
verification command escape backslashes, newlines and tabs so they can be reconstructed.
`verified_symbolic` means the system returned exact zero; `verify_unsolved`
and `verify_timeout` do not change the answer's numeric status. Historical
files have no self-check columns. Unintegrable reference cases left unevaluated
are now `unsolved`; older results may classify them as `verified`.
A closed form for an integral to which the source gives none (`Unintegrable`,
`CannotIntegrate`) is checked like every other answer since 2027-01-01, and counts if it
verifies; before, it was `unverified` and not checked. An answer that still has
an unevaluated integral in it is none.

### No elementary antiderivative

Some integrands of F and H have no elementary antiderivative, and for most of
these rows no formula in other functions is known either: until 2027-01-01 no
answer at all could be right there. Since then the rows are of three kinds,
which `results/summary.md` reports apart.

1. **Formula known.** The row is won by a formula, as before.
2. **No elementary antiderivative.** The row is won by the system's statement
   of that, with the status `verified_nonelementary`, or by a formula in other
   functions that verifies. The rows are in `F_integration/nonelementary.tsv`
   and `H_osr/nonelementary.tsv`, each with its basis: `proved`, a written
   argument ([nonelementary.md](nonelementary.md)), or `FriCAS`, its
   documented statement alone.
3. **Open.** Neither is settled, and the row counts for nobody until it is.

The statement must be an explicit result that the system documents as one. An
integral returned unevaluated is `unsolved` as ever, and so is a message that
nothing was found. Wired are:

- SymPy and Bela: `risch_integrate` returns a `NonElementaryIntegral` for the
  whole integrand. SymPy's documentation: "If this function returns an
  unevaluated Integral in the result, it means that it has proven that
  integral to be nonelementary"; it raises `NotImplementedError` otherwise.
  The adapter calls it after `integrate` returned an integral, within the same
  time limit, and the time counts as part of the answer. Other rows are timed
  as before.
- FriCAS, also through Sage, whose interface passes both on: a formal integral
  of the whole integrand, if that is made of elementary functions. The user
  guide (section Integration): "Given an elementary function to integrate,
  FriCAS returns a formal integral as above only when it can prove that the
  integral is not elementary and not when it cannot determine the integral";
  likewise https://wiki.fricas.org/RischImplementationStatus. An error
  ("implementation incomplete") is no statement, nor is a formal integral of
  an integrand with erf, Ei, Ci, zeta, or an undefined function.
- Not wired: Giac. Its manual says of `risch(exp(-x^2))`, returned
  unevaluated, that the function "has no primitive expressed with the usual
  functions", but `risch` also returns `1/sqrt(x^2+1)` unevaluated (checked
  with Giac 2.1.0), so the output doesn't say which it is.
- Not wired: Maxima. Its manual promises nothing for an integral returned as a
  noun, and says that the algebraic case of the algorithm isn't implemented.
- Not wired: the other systems, for which no such statement is known to us.
  Corrections are welcome.

The basis of FriCAS's statement is its documentation. Others say that its
output does not distinguish a proof from a failure (S. Blake,
https://arxiv.org/abs/2609.25616, section on reach), and it is not always
right: two rows of F have an elementary antiderivative, which verifies, where
FriCAS 1.4.0 returns a formal integral: 362,
`sqrt(c-c*sec(e+f*x))/sqrt(a+a*sec(e+f*x))`, and 424,
`sqrt(c-a^2*c*x^2)*arcsin(a*x)^3`. Both have two square roots whose quotient,
or product, is simpler than they are, and the wiki page says that FriCAS can't
handle dependencies between algebraic expressions. So the basis `FriCAS` is
taken only for an integrand with at most one root of an expression in `x`,
those in the derivatives of its inverse functions included; with more, the row
is open. In FriCAS's own columns a row with this basis confirms itself, so the
summary counts these rows apart. No row has this basis where a proof is known.

A statement is `wrong` if the source gives an elementary antiderivative that
verifies, `unverified` on an open row, and `unsolved` on another row with a
formula. A verified elementary formula, of whichever system, takes a row out
of the second kind at once.

A formula may use the functions of a standard reference (NIST DLMF, Abramowitz
and Stegun) or of widely used software, such as Owen's T. A function that is
defined as the integral asked for is none. The benchmark must be able to
calculate the value without trusting the answer: today the value of an answer
comes from the answering system itself (`EVAL`), or from the adapter's
evaluator, and its difference quotient is compared with the integrand, which
the benchmark calculates independently in plain Julia. A row moves from the
second kind to the first when such a formula is verified.

## Adapters

`lib/adapters/{giac,symbolics,sympy,symj,symengine,groebner,msolve}.jl` define the same
small interface (`OPS`, `EVAL`, `NTERMS`, `NFACTORS`, `UNSOLVED`, `VERSIONS`).
`bela` is SymPy's adapter and SymPy's bench E tasks, included and not copied, on
Bela, which offers SymPy's interface; it adds the one operation of bench D
that Bela has and SymPy does not, the Z-transform.
The subprocess adapters (`maxima`, `fricas`, `sage_<engine>`, `macaulay2`;
`computeengine` keeps one Node.js process per worker) start one process per case, with a script that prints the answer, the
system's own wall time of the call (reported as the warm time; the first-call
time includes the start-up) and, for bench F, the numeric values of the
answer at the check points, so that the generic check applies unchanged.
FriCAS and Macaulay2 come from nixpkgs; SageMath and Maxima use the locked
conda-forge environment described below. The Sage columns measure an
engine *through Sage's interfaces*, which is what the 12000.org tests did for
Giac, Maxima and FriCAS, and the interface shows: Sage's pexpect interface to
giac cannot read an answer that giac prints with a warning (reported as an
error), and a question Maxima asks (the sign of a parameter combination) is
an exception in Sage, where the standalone Maxima column answers it from the
fixed values (`lib/adapters/maxima.jl`, the `retrieve` oracle). Sage runs as
one process per worker (`lib/adapters/sage_server.py`). Their
structure follows the worker files of SymJ.jl's `bench/cas` comparison (MIT),
which pair Symbolics.jl and SymJ.jl with GruntzLimit.jl for limits and
RischIntegrate.jl for integrals, since neither has symbolic integration or
limits of its own. Symbolics.jl's polynomial factorisation goes through its
Nemo extension (`factor_use_nemo`); an operation an adapter maps to `missing`
is reported as `unavailable`. SymJ.jl is not in the General registry at the
time of writing and is pinned by URL and tree hash in `envs/symj`.

## host-2 campaign

`results/host-2/` is the campaign run on a second machine (AMD Ryzen 9
8945HS, 16 threads, 30.6 GiB, a host shared with three virtual machines). It
is the reference host since 2026-11-28 (`results/REFERENCE`): the bench pages,
the tables and the summary give its numbers. `giac-bench`, the Converix virtual
machine of the earlier runs, measured with the checks of their time, stays
published and is compared on the Hosts page.
Every file is copied unchanged from the run that wrote it and named in
`results/host-2/SOURCES.tsv` with its commit and checksum:

- the full campaign at 11b5954, from 2026-11-26 to 2026-11-28: benches A,
  A-interfaces, B, C, D, F, G (base tier), H, I and J for every system, one
  bench per step after ten quiet minutes, with Giac on one thread, the
  numeric check off branch cuts of the integrand and every correction of the
  review of 2026-11-25/26;
- bench E at 6503ecd on 2026-11-28, the suite written for this repository
  (the bench E files of the full campaign measured the earlier suite and are
  not published);
- bench F for Symbolics.jl at fad4bc5 and for SymJ.jl at 98f00de on
  2026-11-28, whose adapters give the integrand the special functions of
  SpecialFunctions.jl and RischIntegrate (`expint`, `sinint`, `gamma` with
  two arguments, ...): in the run at
  11b5954 these were undefined in the adapter, an error before the system
  received the case (the SymJ.jl run at fad4bc5 lost SymJ's own `lambertw`
  and is not published);
- bench D for SymEngine.jl at ae15afc on 2026-11-28, whose adapter passes
  `series` and `det` their arguments in the form SymEngine.jl takes;

- Compute Engine, after the update of its adapter (pull request 2): bench I
  at 8e9ed38 on 2026-12-03; benches F and H at c927f26 on 2026-12-05, after
  the fix of the classification of integrals returned unevaluated (feedback
  of Arno Gourdol): an answer that is an integral left unevaluated, whole or
  as a residual `\mathrm{Integral}` of a partial answer, is unsolved, even
  when the case is interrupted after it (bench F unverified 113 to 68, bench
  H 93 to 47; no other status changed). The F and H files of 2026-12-03, and
  a rerun of its disturbed bench H cases on 2026-12-04, are in the review
  archive;
- the hard tier of bench G at fad4bc5 on 2026-11-29, for every system of
  bench G, one system after another on a quiet host (load 1.0 to 2.7). The
  five files over 50 MB, which hold the full bases (up to 104 MB, over
  GitHub's file and Pages limits), are published here as
  `G_groebner_hard_<system>_summary.tsv` (`tools/g_hard_summary.py`: the
  same records without the bases and the inputs); the full files of every
  system are assets of the release
  [`results-host-2-ghard-20261128`](https://github.com/casbench/casbench.github.io/releases/tag/results-host-2-ghard-20261128),
  compressed with xz, with their `SHA256SUMS`. `SOURCES.tsv` gives the
  checksum of each summary and, as `sha256_as_written`, that of its full
  file.
- the full campaign at faa387a, from 2026-12-06 to 2026-12-09 (run
  `20261206_host2_full_faa387a`): benches A, A-interfaces, B, C, D, E, F, G
  (base tier and hard tier), H, I and J for every system, one bench per
  step after ten quiet minutes, on a quiet host (load 0.4 to 1.5 at each
  start). RSSN joins benches B, D, F, H and I; SymJ.jl integrates through
  SymJIntegrate. This run predates pull request 9 (merged 2026-12-07), so
  the SymJ.jl adapter's Fresnel and polylog names and the classification of
  declining exceptions as unsolved apply from the next campaign. The five
  hard-tier files over 50 MB are published here as
  `G_groebner_hard_<system>_summary.tsv` and their full files as assets of
  the release
  [`results-host-2-full-20261206`](https://github.com/casbench/casbench.github.io/releases/tag/results-host-2-full-20261206),
  compressed with xz, with their `SHA256SUMS`; the other hard-tier files are
  published in full. Every current file above comes from this run; the
  earlier runs' files are in the git history.

Known limits of these files: the Symbolics.jl and SymJ.jl adapters have no
symbolic form for `FresnelC`, `FresnelS` or `polylog` (bench F cases 613 to
615 and 631 to 633), and the Symbolics.jl adapter none for `LambertW` (634 to
636): these cases are errors of the adapter, which never reach the system;
bench F case 444 for Sage/Giac has changed status from run to run. Bench F
case 137 for Sage/FriCAS is an integral returned unevaluated recorded as
unverified (its numeric check interrupted, before the fix above); a rerun
on 2026-12-04 timed out after its warm-up case had, and in the full campaign
of 2026-12-06 it timed out. On the earlier host `giac-bench`, 18 bench F answers
in special functions (Si, li) to integrals without a closed form were
taken for unevaluated integrals by the pattern of that time and counted
unsolved; that host is not remeasured. A NixOS
build on the host ran from 21:38:55 to 21:42:15 on 2026-11-27, during bench H for
SymPy: cases 638 to 641 of that file were measured at a load of 6.4 to 6.8
(their `load_avg` column), so their times are indicative; their statuses are
not near a limit. Builds of another project ran on the host during bench F
for Symbolics.jl on 2026-11-28, mostly from 12:50 to 13:30: 87 cases of that
file were measured at a load above 4.5 (up to 10.8; their `load_avg` column),
mostly cases 23 to 125. None changed status against the quiet run at 11b5954;
their times are indicative (about 15 % longer in median, against 1.00 for the
cases measured on a quiet host). Cases 304 and 315 of that file reach the
memory limit of 5 GiB in one run and not in the other.

All runs were written under the neutral host name (`BENCH_HOST`), so the
files need no renaming: `sha256_as_written` equals `sha256` in `SOURCES.tsv`,
except for the summaries of the hard tier.
Earlier host-2 files, from the partial campaign of 2026-11-23 to 26, are in
the git history.

## Reproducing on another machine

`BENCH_HOST=<name> nix run .#bench` writes under `results/<name>/`, with that
machine's `machine.txt` and `environment.txt`; `<name>` is also the host
recorded in `machine.txt`, so a neutral name keeps the machine's own name out
of the published files, and `environment.txt` keeps only the `JULIA_*`
variables. When results are committed, the site's Hosts page shows each host.
Differences can arise from the machine, software versions, inputs, checks or
budgets, as well as a benchmark error. Calibration provides context about the
machine; it is not a conversion factor for comparing raw times across hosts.

## Reproducibility notes

- SageMath 10.10 and Maxima 5.50.0 are provided by conda-forge, with every
  dependency pinned in `envs/sage/pixi.lock`. A Nix FHS wrapper runs these
  builds on NixOS; the environment is installed before measurement. Sage's
  Giac and FriCAS backends use the Nix-pinned binaries, while Sage/Maxima uses
  the locked Maxima build. Wrapper startup is included where the benchmark
  measures process startup. The FHS wrapper requires Linux user namespaces;
  the first installation needs network access to the locked packages. Historical
  results retain their original versions.
- Inputs are never drawn at run time. The semiprimes of bench C were produced
  once by `C_ifactor/generate_inputs.jl` (next prime after fixed starting
  points) and pasted into `inputs.jl`.
- The reported numbers are those of `host-2`, a physical machine (AMD
  Ryzen 9 8945HS, 16 threads, 30.6 GiB, NixOS) that also runs three virtual
  machines; the measured runs waited for ten quiet minutes before each bench.
  Frequency scaling is not controlled. Treat sub-millisecond differences as
  indicative. The earlier reference, `giac-bench`, was a Converix virtual
  machine (6 vCPU of an Intel Core i5-13500T, 7 GiB, NixOS).
- To reproduce a historical environment, check out the harness and submodule
  revisions recorded for that run, then use `nix run .#bench` with its
  `flake.lock` and manifests. The pins on the current branch can be newer than
  the published measurements. The Giac.jl submodule is pinned to its latest
  release, 0.14.3. SymJ.jl has no published release or tag; its Git commit is
  pinned and its development status is recorded. `nix flake metadata .
  --json` prints the pinned nixpkgs revision.
- CI does not run the benches; it checks that `tables/`, `figures/` and
  `results/summary.md` are what `make_tables.jl` produces from the committed
  results, and tests the site generator.

## Site

`tools/site/build.sh OUT` generates the pages from `results/` with
`tools/site/sitegen.py` and builds them with the pinned Hugo
(`tools/site/install_hugo.sh DIR`), the Hextra theme and the
[site-kit](https://github.com/s-celles/site-kit) module, pinned in
`site/go.mod`; nothing is written inside the repository. The site follows
the site-kit SPEC named in `site-kit.json` (the four project sites share it):
`.github/workflows/site.yml` builds it twice, runs site-kit's
`check_site.py` and `compare_builds.py` at the pinned tag (two builds of one
commit must be identical, so no build time is written), and deploys it to
GitHub Pages. The tables keep this site's own `site/assets/js/tables.js`
(per-column filters, multi-key sorting, CSV export) in place of site-kit's.
Case pages stay out of Hextra's sidebar and search index (`llms-full.txt`
has every case as text): listed in the sidebar of every page, three thousand
cases made each page 3 MB and the site 4 GB.

## Planned

- The per-integral grades of the 12000.org reports as a column of bench F.
- Reduce, which is not in nixpkgs, and Rubi, which needs Mathematica, are the
  two systems of the 12000.org tests not run here.
- giac-wasm, once it is published: the Giac engine compiled to WebAssembly,
  driven through Node.js as the Compute Engine is (`lib/adapters/computeengine.jl`),
  on every bench where Giac.jl runs, so that one engine is compared through
  three paths (Giac.jl, Sage/Giac, giac-wasm). A WebAssembly build may lack
  parts of the native one (threads, the libraries behind integer and
  polynomial factorisation or Gröbner bases); the coverage of bench D and the
  statuses of benches C, G and J will show what it has, rather than an
  assumption.
