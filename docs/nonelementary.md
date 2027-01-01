# Integrals without an elementary antiderivative

The arguments for the rows with the basis `proved` in
`F_integration/nonelementary.tsv`. An antiderivative always exists as a
function; the question is whether a formula exists. "Elementary" means
built from the variable and constants by arithmetic, roots, exponentials, and
logarithms, so also by trigonometric and hyperbolic functions and their
inverses. A parameter is a constant; a symbolic exponent is generic, not a
particular number. "Classical functions" are elementary functions and
erf, the Fresnel integrals, li, Ei, Si, Ci, Shi, and Chi.

Each row of the table names its argument. Where it names two, either one is
enough. The residues given there were also computed as contour integrals of the
integrand at the benchmark's first set of parameter values.

## Theorems used

- **Liouville, Ostrowski.** If `f` in a differential field `K` with the constants
  `C` has an elementary antiderivative, then `f = v' + sum c_i u_i'/u_i` with
  `v`, `u_i` in `K` and `c_i` constant (after an extension of the constants).
- **Singer, Saunders, Caviness**, "An extension of Liouville's theorem on
  integration in finite terms", SIAM J. Comput. 14 (1985) 966-990, Theorem 1.1.
  If functions like erf, the Fresnel integrals, and li are allowed too, only
  terms `c w' exp(-w^2)` and `c u'/log(u)`, with ingredients algebraic over
  `K`, are added to Liouville's form. `Ei(w) = li(exp(w))` is covered, and with
  it Si, Ci, Shi, and Chi.
- **Rosenlicht**: if `w` and `exp(w)` are both algebraic over `C(x, exp(x))`,
  then `w = r x + s` with `r` rational.
- **Hoelder**: Gamma satisfies no algebraic differential equation over
  `C(x)`, so `x`, `psi`, `psi'`, `psi''`, ... are algebraically independent.

## Lemma 1 (coefficients of the exponential)

Let `X = exp(lambda x)`, and let `f` be algebraic over `C(x, X)` (or over
`C(x, x^m, X)`). Expand `f` at `X = 0` as a series `sum g_k(x) X^k`, with
fractional powers allowed and coefficients algebraic over `C(x)`. If `f` has an
elementary antiderivative, then for every `k != 0` the single term
`g_k(x) exp(k lambda x)` has the antiderivative `v_k(x) exp(k lambda x)`, with
`v_k` algebraic over the field of the `g_k`.

Proof. Write `f = v' + sum c_i u_i'/u_i` and expand. With `u = u_0 X^s (1 + e)`
one has `u'/u = s lambda + u_0'/u_0 + (log(1+e))'`, and `log(1+e)` is a series
with coefficients in the same field. Compare the coefficients of `X^k`.

With the classical functions, the added terms are `X^r w'/w` with `w = r x + s`,
and similar ones for erf. They touch only finitely many `k`. So if
`g_k exp(k lambda x)` has no antiderivative `v_k exp(k lambda x)` for infinitely
many `k`, then `f` has no antiderivative in classical functions.

In the rows here `f = g(x) P(X)` with `g = x^-j` (`j = 1, 2, ...`), or `g = x^m`
with `m` not in `0, 1, 2, ...`, up to a linear change of `x`. For `g = x^-j`,
`v' + k lambda v = x^-j` has no rational solution, because a pole of `v` of order
`i` gives one of order `i+1` in `v'`. For `g = x^m` put `v = x^m q`:
`q' + (m/x + k lambda) q = 1`; `q` has no poles since `m` is not a whole number,
its degree is 0, so `q = 1/(k lambda)`, and `m q/x = 0` is false.

## Lemma 2 (residues)

Let `f` be as in Lemma 1, and let `x_1, x_2, ...` be infinitely many poles of `f`
at the zeros of one irreducible factor `Q(x, X)` of its denominator. If `f` has an
antiderivative in classical functions, its residues at the `x_k` have only
finitely many values.

Proof. `v'` has no residue. The residue of `c u'/u` is `c` times the order of `u`
at `x_k`. An irreducible polynomial `P(x, X)` other than `X` and its derivative
`P'` have no common factor, so their resultant is a nonzero function of `x`
alone, and the two have finitely many common zeros: the orders are bounded. (For
`u` algebraic over `C(x, X)`, the orders of the coefficients of its equation
bound its order.) That gives finitely many values. The terms for erf, li, and Ei
have finitely many poles, since `w = r x + s`.

All residue functions in the table are algebraic in `x_k` (or `t_k`, `u_k`,
`z_k`, after the substitution named) and not constant, and these points go to
infinity, so infinitely many values occur.

## Lemma 3 (symbolic powers: 187, 355)

187 with `t = log(e+fx)` is `t^p (A + B X)^q` up to constants and a shift,
`X = exp(t)`, `A, B != 0`. 355 is `x^m (1 + sec y)^n`. Write both as `x^m W`, where
`W'/W = n L(X)` is rational in `X`, `L(0) = 0`, and `W = const != 0` at `X = 0`.
The automorphisms `x^m -> c x^m` and `W -> c W` commute with the derivative, so
only `v = x^m W p` with `p` in `C(x, X)` can contribute:
`1 = p' + n L p + (m/x) p`. Expand at `x = infinity`, `p = x^k p_k(X) + ...`. If `k > 0`, the top coefficient gives `p_k = const/W`,
which is not in the field. If `k = 0`, `p_0' + n L p_0 = 1`; at `X = 0` the left side
has no constant term (`p_0'` has none, and `p_0` has no pole there). If `k < 0` the
equation fails. For numbers `m > 0` and `n` that are not whole the same holds,
since logarithmic terms have order `x^0` and lower.

## Lemma 4 (one primitive function in the integrand)

Let `T'` be in `k`, `T` transcendental over `k`, and `f = g T + h` with `g`, `h` in
`k`. If `f` has an antiderivative in classical functions, then `g = p' + c T'`
with `p` algebraic over `k` and `c` constant.

Proof. Expand Liouville's form at `T = infinity`. Logarithmic terms and the
terms of erf and li are `O(1)`. In `v = p_n T^n + ...` the top coefficients are
constant, and `n > 2` would make `T` algebraic. So the coefficient of `T` is
`p_1' + 2 p_2 T'`.

- **459**: arccot(coth y) has the derivative sech(2y) up to the factor `b`,
  `T = arctan(tanh(a+bx))`, `g = 1/(e+fx)`. `g` has the residue `1/f` at
  `x = -e/f`; `p'` has none, and `T'` has no pole along `x = -e/f`.
- **465**: `T = arcsec(cx)`, `g = x^6/(d+e x^2)^(5/2)`. At infinity `g` has the
  residue `-5d/(2 e^(7/2))` up to sign; `p'` has none, and `T' = O(x^-2)` has none.
- **610**: reduces by parts to `exp(d x^2) erf(bx)/x`. `g = exp(d x^2)/x` has a
  residue at `x = 0`.
- **611**: `T = erf(a+bx)`, `g = 1/(c+dx)`, which has a residue.
- **612**: `T = erfi(a+bx)`, `g = x^4 exp(c+d x^2)`. `p = q exp(d x^2)` needs
  `q' + 2 d x q = x^4`, which no polynomial solves.
- **617**: `E_n(y) = y^(n-1) Gamma(1-n, y)`, `y = a+bx`. `T = Gamma(1-n, y)`,
  `g = y^(n-1)/(c+dx)`, and `p = y^(n-1) q` needs
  `q' + (n-1) b q/y = 1/(c+dx)`, which is impossible at `x = -c/d`. For
  `n = 0, -1, -2, ...` there is a formula with Ei.
- **621**: `T = Ci(y)`, `g = x^m`. So `p = x^(m+1)/(m+1) + const`, and
  `x^(m+1) cos(y)/y` is left. Its part with `exp(iy)` needs
  `h' + (i b + m/x) h = x/(2y)`, impossible at the simple pole `y = 0`. An Ei term
  has no factor `x^m`. For `m = 0, 1, 2, ...` there is a formula.

## Single arguments

- **168**, `x^2/sqrt(exp(x)+x)`. Lemma 1 with `X = exp(x)`: the coefficients are
  `x^(3/2-k) exp(kx)`, `k = 0, 1, 2, ...`, so infinitely many terms need erfi. Also
  directly: put `y = sqrt(exp(x)+x)`, `y' = (y^2-x+1)/(2y)`. `v` has no poles, so it
  is a polynomial in `x` and `y`, odd in `y`, `v = sum a_j(x) y^j`. The top
  coefficient gives `a_J' + (J/2) a_J = 0`, so `a_J = 0`. The logarithmic terms
  cancel, because `exp(x)` is the only unit and is even in `y`.
- **423**, with `t = arcsin(cx)`: `cos(t)/(sqrt(sin t) (a+bt)^2)`. Lemma 1 with
  `X = exp(it)`: all coefficients are constants times `(a+bt)^-2`.
- **629**, `psi'(a+bx)/x^3`. Let `K = C(x, psi, psi', ...)` and
  `F = v + sum c_i log(u_i)` with the highest derivative `psi^(n)` in `v`, `u_i`. `F'`
  contains `psi^(n+1)` with the coefficient `dF/dpsi^(n)`. If `n > 0` this is 0, so
  `psi^(n)` can be replaced by a constant. If `n = 0`, `dF/dpsi = x^-3` and the rest
  `dF/dx = 0`, which contradict each other by the mixed derivative.
- **608**, `cos(a+bx) g(x)` with the undefined function `g = f^(-2)`. The
  statement is that no formula that is elementary in `x`, `g`, and its derivatives
  `g'`, `g''`, ... is an antiderivative for every `g`. Such a formula would give an
  elementary antiderivative of `cos(a+bx)/x` for `g = 1/x`, whose part `exp(ibx)/x`
  has none by the equation `v' + i b v = 1/x` of Lemma 1. Also directly: `g`, `g'`, ...
  are algebraically independent, so, as for 629, the highest derivative in `F` can
  be replaced by a constant until `F` has no `g` at all; but `F'` has.
- **T** (166, 219, 267, 482, 500). Each is, by completing the square, a sum of
  `exp(c u^2)/(u - s)` with `s != 0`. Classical functions give
  `h' + 2 c u h + d_g 2u/(u^2-g)` as the factor of `exp(c u^2)`. `h` has no poles, and
  the last term has equal residues at `s` and `-s`, but `1/(u-s)` has the residues 1
  and 0.

## Rows with a formula in Owen's T

    T(h, a) = 1/(2 pi) int_0^a exp(-h^2 (1+t^2)/2)/(1+t^2) dt

is an established function (Owen, "Tables for computing bivariate normal
probabilities", Ann. Math. Stat. 27 (1956); `OwenT` in Mathematica, `owens_t` in
SciPy and Boost), and 166, 219, 267, 482, 500, and 612 have formulas with it, from

    int exp(c u^2)/(u-s) du = exp(c s^2) (Ei(c (u^2-s^2))/2 + 2 pi i T(s sqrt(2c), i u/s))

They have no elementary antiderivative all the same, so the statement is right;
a formula counts as well.
