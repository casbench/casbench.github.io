# The check shared by benches F and H: the derivative of an antiderivative
# returned by a system, by a central finite difference of the system's own
# numeric evaluation of its answer, against the integrand evaluated in plain
# Julia (complex arithmetic, SpecialFunctions) at six candidate real points,
# with the parameters at fixed values; at least four usable points are required. Optionally, the
# answer is compared with a certified antiderivative up to a constant.

using .BenchCommon: numeq
isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "mapleish.jl"))
using .Mapleish

# fixed values of the parameters (bench F); bench H chooses per rule among candidate sets
const FPARAMS = Dict(:a => 1.7, :b => 0.6, :c => 2.3, :d => 1.1, :e => 0.7, :f => 1.3, :g => 0.9, :h => 1.9, :m => 2.5,
                     :n => 1.5, :p => 0.8, :q => 1.2, :r => 2.1, :s => 1.9, :k => 2.0, :j => 0.35, :i => 0.65,
                     :A => 1.4, :B => 0.9, :C => 2.2, :D => 0.5, :F => 1.6)
# The second set of parameter values (feedback of Arno Gourdol, 2026-12-04): the same values, each parameter keeping its
# sign, with their order reversed among the parameters of one sign, so that every relation a > b of the first set is
# a < b in the second. An antiderivative right only on one side of such a relation (bench F case 485: a branch of a
# complex square root, right for a < b and wrong for a > b) fails one of the two. The signs are kept because the
# adapters tell some systems the sign of each parameter (Maxima, Sage: assume(a > 0)): a negative value would check an
# answer outside what the system was told.
function reversed_params(params)
    out = Dict{Symbol,Float64}()
    for positive in (true, false)
        ks = sort!([k for (k, v) in params if k !== :x && (v > 0) == positive && v != 0]; by = k -> (params[k], string(k)))
        vs = [Float64(params[k]) for k in ks]
        for (k, v) in zip(ks, reverse(vs))
            out[k] = v
        end
    end
    for (k, v) in params
        (k === :x || haskey(out, k)) || (out[k] = Float64(v))
    end
    out
end
const FPARAMS2 = reversed_params(FPARAMS)

# Fixed candidate points in (0, 1); per-case singular or non-real points are
# skipped after checking the integrand at x and x ± h. Arithmetic is Float64.
const FPOINTS = (0.21, 0.31, 0.43, 0.57, 0.71, 0.83)
# Further points for an integrand that is not real, finite, and off its cuts at four of FPOINTS (sqrt(x-2) at none of
# them): real ones beyond 1, then points off the real axis in both half planes, where an antiderivative has the
# integrand as its derivative too, in principal values. Until 2026-12-31 no answer to such a case could be verified.
const FEXTRA_REAL = (1.3, 1.7, 2.3, 3.1)
const FEXTRA_COMPLEX = (0.37 + 0.41im, 0.83 - 0.29im, 1.7 + 0.6im, 2.9 - 0.8im, 0.52 - 0.67im, 1.2 + 0.35im)
const FEXTRA = (FEXTRA_REAL..., FEXTRA_COMPLEX...)
const FNAMES = Symbol[:x; sort!(collect(keys(FPARAMS)); by = string)]

# Only expressions built from entire operations with nonnegative integer
# powers are asserted analytic at the complex sample. This is deliberately
# conservative: other expressions can be analytic, but are not asserted so.
function entire_integrand(source::AbstractString)
    tree = try Mapleish.julia_expr(source) catch; return false end
    function entire(ex)
        ex isa Number && return true
        ex isa Symbol && return true
        ex isa Expr && ex.head == :call || return false
        op, args = ex.args[1], ex.args[2:end]
        op in (:+, :-, :*, :sin, :cos, :sinh, :cosh, :exp) && return all(entire, args)
        op == :^ && length(args) == 2 && args[2] isa Integer && args[2] >= 0 && return entire(args[1])
        false
    end
    entire(tree)
end
const FCOMPLEX_POINT = 0.57 + 0.125im

# Screen local analyticity for a deliberately limited expression grammar at
# the requested sample, after substituting the case's fixed parameters.
# Unknown functions, poles and principal branch cuts fail closed. A finite
# nonzero denominator and a non-cut branch argument have an open analytic
# neighbourhood; Float64 screening at the finite-difference stencil adds a
# practical margin but is not a rigorous branch certificate.
function analytic_complex_sample(source::AbstractString, params::AbstractDict = FPARAMS;
                                 point::Complex = FCOMPLEX_POINT)
    tree = try Mapleish.julia_expr(source) catch; return false end
    depends_on_x(ex) = ex === :x || (ex isa Expr && any(depends_on_x, ex.args))
    nonzero(z) = isfinite(abs(z)) && abs(z) > 1e-10
    offcut(z) = nonzero(z) && (real(z) > 0 || abs(imag(z)) > 1e-8 * max(1, abs(z)))
    function evaluate(ex, z)
        ex isa Number && return ComplexF64(ex)
        if ex isa Symbol
            ex === :x && return ComplexF64(z)
            ex === :pi && return ComplexF64(pi)
            ex === :im && return ComplexF64(im)
            haskey(params, ex) || error("unbound symbol")
            return ComplexF64(params[ex])
        end
        ex isa Expr && ex.head === :call || error("unsupported syntax")
        op, args = ex.args[1], ex.args[2:end]
        v = [evaluate(a, z) for a in args]
        value = if op === :+
            sum(v; init=0.0+0.0im)
        elseif op === :- && length(v) == 1
            -v[1]
        elseif op === :- && length(v) == 2
            v[1] - v[2]
        elseif op === :*
            prod(v; init=1.0+0.0im)
        elseif op === :/ && length(v) == 2
            nonzero(v[2]) || error("possible pole")
            v[1] / v[2]
        elseif op === :^ && length(v) == 2
            integer_power = !depends_on_x(args[2]) && iszero(imag(v[2])) && isinteger(real(v[2]))
            if integer_power
                real(v[2]) >= 0 || nonzero(v[1]) || error("possible pole")
            else
                offcut(v[1]) || error("possible power branch cut")
            end
            integer_power ? v[1]^Int(real(v[2])) : v[1]^v[2]
        elseif op in (:sin, :cos, :sinh, :cosh, :exp) && length(v) == 1
            getfield(Base, op)(v[1])
        elseif op in (:tan, :tanh) && length(v) == 1
            denominator = op === :tan ? cos(v[1]) : cosh(v[1])
            nonzero(denominator) || error("possible pole")
            getfield(Base, op)(v[1])
        elseif op in (:log, :sqrt) && length(v) == 1
            offcut(v[1]) || error("possible principal branch cut")
            getfield(Base, op)(v[1])
        else
            error("unsupported analytic operation")
        end
        isfinite(abs(value)) || error("non-finite value")
        value
    end
    h = 1e-5
    try
        all(z -> (evaluate(tree, z); true), (point-h, point, point+h, point-im*h, point+im*h))
    catch
        false
    end
end

# The worker computes this flag before starting the measured operation.
# Direct adapter tests can derive it from the same inputs when unset.
function complex_sample_enabled(source, params)
    selected = BenchCommon.COMPLEX_SAMPLE_ENABLED[]
    selected === nothing ? analytic_complex_sample(source, params) : selected
end

# an integral left unevaluated, in any system's notation: integrate(...), Integral(...), integral(...), Maxima's
# 'integrate(...), Mathilda's Integrate[...], ∫, and LaTeX \int (Compute Engine) or \mathrm{Integral}(...) (a residual integral of a partial answer).
# Anchored, so that the special functions an answer may rightly contain are not taken for one: SinIntegral,
# CosIntegral, sin_integral(, log_integral(, exp_integral_e( (before 2026-12-04, Integral\b and integral\( matched
# them, and \int was missed: bench F answers of Compute Engine were "returned, not checked", feedback of Arno Gourdol)
const UNEVALUATED = r"(?<![A-Za-z_])(?:integrate|Integral|integral)\(|(?<![A-Za-z_])(?:Integral\b|Integrate\[)|∫|\\int(?![A-Za-z])"
unevaluated(out) = occursin(UNEVALUATED, string(out))

# whether the source gives no antiderivative, only an integral it could not do
no_closed_form(reference) = occursin("Unintegrable", reference) || occursin("CannotIntegrate", reference)

# the forms of an answer given as a list (FriCAS returns one antiderivative per case of a parameter's sign, for
# instance two forms of ∫ 1/(a+b cos x) dx for a² > b² and a² < b²); an adapter that evaluates each form puts them,
# each with its own values, in a field `alternatives`
alternatives(out) = hasproperty(out, :alternatives) ? out.alternatives : ()

# whether the integrand, real at the point, is on a branch cut there: its value at the point (the principal value)
# differs from its value just above or just below the real axis. Bench F case 348 has two cuts that compensate: just
# off the axis the integrand is +0.116 on both sides, on the axis its principal value is -0.116, and the systems' answers
# follow one or the other.
function on_cut(fev, pt, fx; eps = 1e-12)
    side(s) = (q = Dict{Symbol,ComplexF64}(k => v for (k, v) in pt); q[:x] = complex(pt[:x], s * eps); q)
    tol = 1e-6 * max(abs(fx), 1.0)
    for s in (1, -1)
        v = try fev(side(s)) catch; nothing end
        v === nothing && continue
        abs(v - fx) > tol && return true
    end
    false
end

# the value of the integrand at the point x0, or nothing where the check can't use the point: a pole, a jump or a branch
# cut within the stencil x0 +- h and, on the real axis, a value that is not real
function usable_value(fev, params, x0; h = 1e-5)
    at(x) = (q = Dict{Symbol,Number}(params); q[:x] = x; try fev(q) catch; nothing end)
    vals = (at(x0), at(x0 + h), at(x0 - h))
    any(v -> v === nothing || !isfinite(abs(v)), vals) && return nothing
    f = vals[1]
    if x0 isa Real
        any(v -> abs(imag(v)) > 1e-9 * max(abs(v), 1.0), vals) && return nothing
        on_cut(fev, Dict{Symbol,Float64}(k => k === :x ? x0 : v for (k, v) in merge(params, Dict(:x => x0))), real(f)) && return nothing
    end
    any(v -> abs(v - f) > 1e-2 * max(abs(f), 1.0), vals) && return nothing
    f
end

# the value of an answer at a point, or nothing where it has none: a system's infinity or an expression left symbolic makes
# EVAL raise in some adapters, which until 2026-12-31 ended the whole check, the points already right included
function answer_value(out, pt)
    try
        EVAL(out, pt)
    catch err
        err isa InterruptException && rethrow()
        nothing
    end
end

# the difference quotient of an answer computed by its own system with enough digits that nothing cancels, or nothing: an
# adapter that can do that defines EVAL_DERIVATIVE(out, pt, h). Its step is far smaller than the one in Float64, whose own
# error is too large next to a pole (bench H, (a*cos(c+d*x)+b*sin(c+d*x))^n/sin(c+d*x)^n for n = 5, at a distance of 0.0008)
const PRECISE_STEP = 1e-8
function precise_derivative(out, pt, h = PRECISE_STEP)
    isdefined(Main, :EVAL_DERIVATIVE) || return nothing
    v = try
        Base.invokelatest(getfield(Main, :EVAL_DERIVATIVE), out, pt, h)
    catch err
        err isa InterruptException && rethrow()
        nothing
    end
    v isa Number && isfinite(abs(v)) ? ComplexF64(v) : nothing
end

# whether a mismatch between the difference quotient and the integrand is one of the answer, not of its evaluation. The
# values have about 15 digits, so the quotient has an error of 1e-15 |F|/h at least; and where large terms of the answer
# cancel, the quotients to the left and to the right of the point differ by as much as they differ from the integrand,
# while those of a smooth function agree up to h |F''|, and F'' is near the derivative of the integrand unless the answer
# is far off; `bend` is h times that derivative.
function resolved_mismatch(Fp, F0, Fm, fx, h, bend)
    off = abs((Fp - Fm) / (2h) - fx)
    values = F0 === nothing ? (Fp, Fm) : (Fp, F0, Fm)
    1e-15 * maximum(abs, values) / h <= 0.1 * off || return false
    F0 === nothing && return true
    second = (Fp - 2F0 + Fm) / h
    min(abs(second), abs(second - bend)) <= 0.1 * off
end

# whether the integrand can be checked at four of FPOINTS with these parameter values
enough_real_points(fev, params) = count(x0 -> usable_value(fev, params, x0) !== nothing, FPOINTS) >= 4

"""
    check_xs(integrand, params)

The points x of the check for an adapter that evaluates its answer inside the system: FPOINTS, and FEXTRA after them
when the integrand has too few usable points among FPOINTS at either set of parameter values.
"""
function check_xs(integrand::AbstractString, params)
    for p in (params, BenchCommon.SECOND_PARAMS[], BenchCommon.GENERAL_PARAMS[])
        p === nothing && continue
        q = Dict{Symbol,Float64}(k => Float64(v) for (k, v) in p)
        fev = try make_evaluator(String(integrand), Symbol[:x; sort!([k for k in keys(q) if k !== :x]; by = string)]) catch; return FPOINTS end
        enough_real_points(fev, q) || return (FPOINTS..., FEXTRA...)
    end
    FPOINTS
end

# The status of an answer whose integrand has fewer than four usable points among FPOINTS: verified if its derivative is
# the integrand at four points at least, those of FEXTRA included, and at every one that can be evaluated. A mismatch at
# a point of FEXTRA is never `wrong`: Maxima answers its own questions about x at 0.57, and an answer may
# be meant for the real axis only. Where the integrand is small the tolerance would accept any derivative, so a point
# counts only if the two also agree within 1 % of the integrand's value.
function check_extra_points(out, fev, params, npts, samples; h = 1e-5)
    for x0 in FEXTRA
        fx = usable_value(fev, params, x0)
        fx === nothing && continue
        at(x) = (q = Dict{Symbol,Number}(params); q[:x] = x; answer_value(out, q))
        Fp, Fm = at(x0 + h), at(x0 - h)
        (Fp === nothing || Fm === nothing) && continue
        dF = (Fp - Fm) / (2h)
        isfinite(abs(dF)) || continue
        abs(dF - fx) <= 2e-4 * max(abs(fx), 1.0) + 1e-7 || return (:unverified, "mismatch at the further point x=$x0: F'=$dF f=$fx")
        abs(dF - fx) <= 1e-2 * abs(fx) || continue
        npts += 1
        push!(samples, "$x0:$(round(ComplexF64(dF); sigdigits = 5))/$(round(ComplexF64(fx); sigdigits = 5))")
    end
    npts >= 4 ? (:verified_numeric, "") : (:unverified, "")
end

"""
    check_integral(out, integrand, reference; params = FPARAMS, certified = nothing)

Status and note for the answer `out` of a system to `∫ integrand dx`.
`reference` is the antiderivative the source gives (for the leaf-count grade;
"Unintegrable" means no closed form); `certified`, when given, is a Julia
expression text of a proved antiderivative (bench H), compared with the answer
up to a constant at the check points.
"""
function check_integral(out, integrand::String, reference::String; params::Dict{Symbol,Float64} = FPARAMS,
                        certified = nothing, real_points = FPOINTS, complex_point = nothing)
    forms = alternatives(out)
    if length(forms) > 1
        # each form is checked at the fixed parameter values the system received: the form for the case those
        # values are in verifies, the others need not (before 2026-11-26 a list was never evaluated: unverified)
        rs = [check_integral(a, integrand, reference; params, certified, real_points, complex_point) for a in forms]
        n = length(forms)
        k = findfirst(r -> r[1] == :verified_numeric, rs)
        k === nothing || return (:verified_numeric, "form $k of the $n returned verifies at the fixed parameters; " * rs[k][2])
        all(r -> r[1] == :wrong, rs) && return (:wrong, "each of the $n forms returned fails; form 1: " * rs[1][2])
        return (:unverified, "none of the $n forms returned verifies; " *
                             join(("form $j: " * first(string(r[1]) * ", " * r[2], 70) for (j, r) in enumerate(rs)), "; "))
    end
    s = string(out)
    leaves = leaf_count(s); ref = leaf_count(reference)
    grade_note(st) = isempty(reference) ? "leaves=$leaves" : no_closed_form(reference) ? "reference has no closed form; leaves=$leaves" :
        (g = st == :verified ? (leaves <= 2ref ? "A" : "B") : st == :wrong ? "F" : "ungraded";
         "grade=$g leaves=$leaves ref=$ref")
    if no_closed_form(reference)
        # the source found no formula; one that a system finds is checked like any other (until 2027-01-01 it was
        # returned as unverified, not checked). An answer with an integral left in it is none.
        unevaluated(s) && return (:unsolved, "reference has no closed form; returned unevaluated, as the reference; " * grade_note(:unsolved))
    end
    names = Symbol[:x; sort!(collect(keys(params)); by = string)]
    fev = try
        make_evaluator(integrand, names)
    catch err
        return (:unverified, "integrand not evaluable in plain Julia: " * first(sprint(showerror, err), 80))
    end
    cev = certified === nothing ? nothing : (try make_evaluator(certified, names) catch err; nothing end)
    h = 1e-5
    npts = 0
    ncut = 0
    nsmall = 0                               # points where the integrand is too small for the tolerance to tell
    mismatch = String[]                      # points where the answer's derivative is not the integrand
    nunresolved = 0                          # points where they differ and Float64 can't tell whether the answer does
    samples = String[]
    Fvals = Tuple{Float64,ComplexF64}[]      # (x0, F(x0)) for the comparison with the certified antiderivative
    for x0 in real_points
        pt = Dict{Symbol,Float64}(params); pt[:x] = x0
        fx = try fev(pt) catch err; nothing end
        (fx === nothing || !isfinite(fx)) && continue
        abs(imag(fx)) > 1e-9 * max(abs(fx), 1.0) && continue      # only points where the integrand is real
        fc, fx = fx, real(fx)                 # a small value may be imaginary: below the limit just applied
        # a point on a branch cut of the integrand (its values above and below the real axis differ) is not used: the
        # value there is only a convention (bench F case 348, where every point is on a cut; test/integration_cuts.jl)
        if on_cut(fev, pt, fx)
            ncut += 1
            continue
        end
        ptp = copy(pt); ptp[:x] = x0 + h
        ptm = copy(pt); ptm[:x] = x0 - h
        # Exclude obvious singularities or departures from the real branch
        # on either side of the finite-difference stencil.
        neighbors = (try fev(ptp) catch; nothing end, try fev(ptm) catch; nothing end)
        any(v -> v === nothing || !isfinite(v) || abs(imag(v)) > 1e-9 * max(abs(v), 1.0), neighbors) && continue
        Fp, Fm = answer_value(out, ptp), answer_value(out, ptm)
        (Fp === nothing || Fm === nothing) && continue
        dF = (Fp - Fm) / (2h)
        (isfinite(abs(dF)) && isfinite(abs(fx))) || continue
        F0 = answer_value(out, pt)
        tol = 2e-4 * max(abs(fx), 1.0) + 1e-7     # a central difference of a long printed answer loses a few digits
        # where the integrand is small the tolerance accepts any small derivative, 0 included: a point at which the two
        # don't also agree within 1 % of the integrand's value can be only the fourth, never one of the first three
        agrees(d) = abs(d - fx) <= tol && abs(d - fc) <= 1e-2 * abs(fc)
        digits = ""
        if !agrees(dF)
            d = precise_derivative(out, pt)
            if d !== nothing
                dF = d
                digits = " (more digits)"
                # nothing cancels in this one: a mismatch is the answer's
                abs(dF - fx) <= tol ||
                    return (:wrong, "derivative mismatch at x=$x0: F'=$(dF) f=$(round(fx; sigdigits=6))$digits; " * grade_note(:wrong))
            elseif abs(dF - fx) > tol
                resolved_mismatch(Fp, F0, Fm, fx, h, real(neighbors[1] - neighbors[2]) / 2) ?
                    push!(mismatch, "derivative mismatch at x=$x0: F'=$(dF) f=$(round(fx; sigdigits=6))") : (nunresolved += 1)
                continue
            end
            agrees(dF) || (nsmall += 1; continue)
        end
        npts += 1
        push!(samples, "$(x0):$(round(real(dF); sigdigits=5))/$(round(fx; sigdigits=5))$digits")
        F0 === nothing || push!(Fvals, (x0, ComplexF64(F0)))
    end
    length(mismatch) > nunresolved && return (:wrong, first(mismatch) * "; " * grade_note(:wrong))
    if nunresolved + length(mismatch) > 0
        return (:unverified, "the answer's derivative can't be computed in Float64 at $(nunresolved + length(mismatch)) points (large terms cancel); leaves=$leaves ref=$ref")
    end
    if npts < 3 || npts + nsmall < 4
        few = "fewer than four real points could be evaluated" * (ncut > 0 ? " ($ncut on a branch cut of the integrand)" : "") *
              (nsmall > 0 ? " ($nsmall where the integrand is too small for the tolerance)" : "")
        status, why = real_points === FPOINTS && !enough_real_points(fev, params) ?
                      check_extra_points(out, fev, params, npts, samples) : (:unverified, "")
        status == :verified_numeric &&
            return (status, grade_note(status) * "; $few, further points used; Float64 x:Fprime/f=" * join(samples, ","))
        return (:unverified, few * (isempty(why) ? "" : "; " * why) * "; leaves=$leaves ref=$ref; samples=" * join(samples, ","))
    end
    note = grade_note(:unverified) * "; Float64 x:Fprime/f=" * join(samples, ",")
    if cev !== nothing && length(Fvals) >= 2
        agree = true
        x1, F1 = Fvals[1]
        pt1 = Dict{Symbol,Float64}(params); pt1[:x] = x1
        R1 = try cev(pt1) catch err; nothing end
        if R1 === nothing || !isfinite(R1)
            note = "certified: not evaluable; " * note
        else
            for (xi, Fi) in Fvals[2:end]
                pti = Dict{Symbol,Float64}(params); pti[:x] = xi
                Ri = try cev(pti) catch err; nothing end
                (Ri === nothing || !isfinite(Ri)) && (agree = false; break)
                dF, dR = Fi - F1, Ri - R1
                abs(dF - dR) <= 1e-4 * max(abs(dR), 1.0) + 1e-6 || (agree = false; break)
            end
            note = (agree ? "certified: agree; " : "certified: differ; ") * note
        end
    end
    if complex_point !== nothing
        z = ComplexF64(complex_point)
        pt = Dict{Symbol,Number}(k => v for (k, v) in params); pt[:x] = z
        ptp = copy(pt); ptp[:x] = z + h
        ptm = copy(pt); ptm[:x] = z - h
        fz = try fev(pt) catch; nothing end
        fp = try EVAL(out, ptp) catch; nothing end
        fm = try EVAL(out, ptm) catch; nothing end
        pti_p = copy(pt); pti_p[:x] = z + im*h
        pti_m = copy(pt); pti_m[:x] = z - im*h
        fi_p = try EVAL(out, pti_p) catch; nothing end
        fi_m = try EVAL(out, pti_m) catch; nothing end
        (fz === nothing || fp === nothing || fm === nothing || fi_p === nothing || fi_m === nothing) &&
            return (:unverified, note * "; complex point $z not evaluable")
        dz = (fp - fm) / (2h)
        dzi = (fi_p - fi_m) / (2im*h)
        (isfinite(abs(fz)) && isfinite(abs(dz)) && isfinite(abs(dzi))) || return (:unverified, note * "; complex point $z non-finite")
        tol = 2e-4 * max(abs(fz), 1.0) + 1e-7
        cr_tol = 2e-4 * max(abs(dz), abs(dzi), 1.0) + 1e-7
        abs(dz - dzi) <= cr_tol || return (:unverified, note * "; non-holomorphic or branch-discontinuous answer at $z: real-direction=$dz imaginary-direction=$dzi")
        abs(dz - fz) <= tol || return (:wrong, replace(note, grade_note(:unverified) => grade_note(:wrong); count=1) *
                                      "; complex mismatch at $z: F'=$dz f=$fz")
        short(v) = string(round(real(v); sigdigits=5), imag(v) < 0 ? "" : "+", round(imag(v); sigdigits=5), "im")
        note *= "; complex x=$z Fprime=$(short(dz)) f=$(short(fz))"
    end
    note = replace(note, grade_note(:unverified) => grade_note(:verified); count=1)
    (:verified_numeric, note)
end

"""
    check_two_sets(out, integrand, reference; params, params2, kwargs...)

check_integral at the first set of parameter values, then at the second (`params2`, real points only): an answer is
verified only if it verifies at both, or at the first when the second has too few usable points (said in the note);
it is wrong if it fails at either. The second set is not applied when there is none (`params2 === nothing`) or when
the answer was conditioned on the first set: Maxima asks about the parameters and the adapter answers with the first
set's values (`out.asked`).
"""
function check_two_sets(out, integrand, reference; params = FPARAMS, params2 = nothing, kwargs...)
    r1 = check_integral(out, integrand, reference; params, kwargs...)
    params2 === nothing && return r1
    if hasproperty(out, :asked) && getproperty(out, :asked)
        haskey(params2, FUNCTIONS) && r1[1] == :verified_numeric &&
            return (:unverified, r1[2] * "; not checked with other functions for f and g: the system's questions were answered with the first set")
        return (r1[1], r1[2] * "; second set not applied: the system's questions about the parameters were answered with the first set")
    end
    r1[1] in (:verified_numeric, :unverified) || return r1
    functions = haskey(params2, FUNCTIONS)      # an integrand with undefined functions
    used = sort!([k for k in keys(params2) if uses_parameter(k, integrand)]; by = string)
    functions || any(k -> get(params, k, nothing) != params2[k], used) || return r1     # no parameter changes: nothing more to check
    kw = Dict{Symbol,Any}(kwargs); kw[:complex_point] = nothing
    r2 = check_integral(out, integrand, reference; params = params2, kw...)
    set2 = join(["$k=$(params2[k])" for k in used], " ") * (functions ? " and other functions for f and g" : "")
    r2[1] == :wrong && return (:wrong, "second parameter set ($set2): " * r2[2])
    r1[1] == :verified_numeric || return r1
    r2[1] == :verified_numeric && return (:verified_numeric, r1[2] * "; second set ($set2) verified")
    # an undefined function stands for every function: one choice of it alone verifies nothing
    functions && return (:unverified, r1[2] * "; second set ($set2) not usable: " * first(r2[2], 90))
    (:verified_numeric, r1[2] * "; second set ($set2) not usable: " * first(r2[2], 90))
end

"""
    check_general_set(r, out, integrand, reference; params, params3, kwargs...)

The result `r` of the check, unless the answer has no value at any point of the first set although the integrand has:
then the result at `params3`, the first set with its negative integer exponents moved to half-integers. A formula for
a symbolic exponent m often has no value at a negative integer (2F1(1, m+1; m+2; z), where the integral has a
logarithm instead) and is right at every other m that the rule admits. The note says so.
"""
function check_general_set(r, out, integrand, reference; params, params3 = nothing, kwargs...)
    (params3 === nothing || r[1] != :unverified) && return r
    hasproperty(out, :asked) && getproperty(out, :asked) && return r
    q = Dict{Symbol,Float64}(k => Float64(v) for (k, v) in params)
    fev = try make_evaluator(integrand, Symbol[:x; sort!([k for k in keys(q) if k !== :x]; by = string)]) catch; return r end
    enough_real_points(fev, q) || return r
    for x0 in FPOINTS
        v = answer_value(out, merge(q, Dict(:x => x0)))
        v isa Number && isfinite(abs(v)) && return r          # it has a value: the first set decides
    end
    kw = Dict{Symbol,Any}(kwargs); kw[:complex_point] = nothing
    g = check_integral(out, integrand, reference; params = params3, kw...)
    used = sort!([k for k in keys(params3) if get(params, k, nothing) != params3[k]]; by = string)
    set3 = join(["$k=$(params3[k])" for k in used], " ")
    g[1] in (:verified_numeric, :wrong) || return r
    (g[1], "no value at the first set, where an exponent is a negative integer; checked with $set3: " * g[2])
end
