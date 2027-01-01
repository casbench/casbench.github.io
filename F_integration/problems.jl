# Bench F: a fixed sample of Nasser M. Abbasi's independent integration tests
# (12000.org, Summer 2024 edition), drawn by F_integration/sample.jl: three
# entries from each of the 215 test files of the 2023 SymPy-format archive
# (639 integrals, with the optimal antiderivative the test file gives).
#
# Each adapter maps :integrate_text to (integrand::String, var::String) ->
# answer, translating the Maple-like text to its own syntax (lib/mapleish.jl).
#
# Check (plain Julia, system-neutral): the derivative of the answer, by a
# central finite difference computed with the system's own numeric evaluation
# of its answer, equals the integrand evaluated in plain Julia (complex
# arithmetic, SpecialFunctions for erf, Ei, gamma, ...) at six candidate real
# points, with at least four usable, and at a complex point for integrands
# recognised as locally analytic there. Parameters are fixed. Unevaluated integrals are unsolved,
# including entries whose source reference says "Unintegrable".
#
# The note carries the leaf counts of the answer and of the reference; the
# grade of the 12000.org tests is A when the answer is right and not more
# than twice the size of the reference, B when right but larger, F otherwise
# (their C grade, a right answer of lower quality, is not reproduced).

isdefined(Main, :check_integral) || include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

function read_sample()
    rows = NamedTuple[]
    for (i, line) in enumerate(eachline(joinpath(@__DIR__, "sample.tsv")))
        i == 1 && continue
        f = split(line, '\t')
        length(f) == 7 || continue
        push!(rows, (id = parse(Int, f[1]), file = String(f[2]), line = parse(Int, f[3]), integrand = String(f[4]),
                     var = String(f[5]), steps = parse(Int, f[6]), reference = String(f[7])))
    end
    rows
end

const SAMPLE = read_sample()
# Values of their own for the rows at which FPARAMS is a degenerate point of the problem, where the general
# antiderivative, the source's included, has no value. Row 99: at k = 2, n = 1.5 the angle (Pi-2*k*Pi)/n is -2*Pi, the
# quadratic has a double root, and every formula divides by sin(-2*Pi) = 0; at k = 1 the angle is -2*Pi/3.
const ROW_VALUES = Dict(99 => Dict(:k => 1.0))
# the two sets of parameter values of a row. An integrand with undefined functions has a choice of functions in each
# (lib/mapleish.jl, STAND_INS), and whole numbers for the symbols in the orders of their derivatives.
function row_params(r)
    params, params2 = merge(FPARAMS, get(ROW_VALUES, r.id, Dict{Symbol,Float64}())), FPARAMS2
    isempty(undefined_functions(r.integrand)) && return params, params2
    orders = symbolic_orders(r.integrand)
    (merge(params, Dict(FUNCTIONS => 1.0), Dict(k => 2.0 for k in orders)),
     merge(params2, Dict(FUNCTIONS => 2.0), Dict(k => 3.0 for k in orders)))
end
function integration_problem(r)
    params, params2 = row_params(r)
    sample = analytic_complex_sample(r.integrand, params) ? FCOMPLEX_POINT : nothing
    (name = "$(r.id) " * replace(r.file, r"\.txt$" => "") * ":" * string(r.line) * " " * first(r.integrand, 60),
     op = :integrate_text, args = V -> (r.integrand, r.var, params),
     real_points = FPOINTS, complex_point = sample,
     known = r.reference,         # the antiderivative that the source gives (lib/nonelementary.jl)
     params2 = params2,            # the second set of parameter values (lib/integration_check.jl, check_two_sets)
     check = o -> check_two_sets(o, r.integrand, r.reference; params = params, params2 = params2,
                                 real_points=FPOINTS, complex_point=sample),
     note = "int " * first(r.integrand, 120) * " dx; reference " * first(r.reference, 100) *
            (sample === nothing ? "; no complex analyticity asserted" : "; complex sample $sample (local syntax, poles and principal cuts screened at stencil)"),
     accept_unsolved = occursin("Unintegrable", r.reference) || occursin("CannotIntegrate", r.reference))
end
const PROBLEMS = [integration_problem(r) for r in SAMPLE]
