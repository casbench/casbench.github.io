# Conditions of the OSR rules that are equations between parameters, such as `m == n - 1` for
# ∫ x^m (a + b x^n)^p dx: the closed form of the rule holds only under the equation, so the integrand that a system gets
# has the equation put in, x^(n-1) (a + b x^n)^p. Until 2027-01-01 a system got x^m (a + b x^n)^p and no word of the
# condition: an integral with another answer, or with no closed form at all.
#
# Each equation is solved for one parameter in which it is linear, and the solution replaces the parameter in the
# integrand, in the certified replacement, and in the other conditions. Which parameter, by this rule alone:
#   1. one that the integrand has, in the exponent of a power if there is such a one;
#   2. of these, one that leaves the integrand with the fewest leaves;
#   3. of these, the one that the rule's own replacement has the least often;
#   4. of these, the first in the alphabet.
# No system and no result enters the choice.

# a polynomial in the parameters: products of parameters (sorted, with repetition) => coefficient
const ParameterPolynomial = Dict{Vector{Symbol},Float64}
clean(p) = filter(kv -> kv[2] != 0, p)
add(p, q, c = 1.0) = clean(mergewith(+, p, ParameterPolynomial(k => c * v for (k, v) in q)))
function multiply(p, q)
    r = ParameterPolynomial()
    for (k, v) in p, (l, w) in q
        m = sort!([k; l]; by = string)
        r[m] = get(r, m, 0.0) + v * w
    end
    clean(r)
end

# the polynomial of an expression, or nothing
function parameter_polynomial(ex)
    ex isa Real && return clean(ParameterPolynomial(Symbol[] => Float64(ex)))
    ex isa Symbol && return ParameterPolynomial([ex] => 1.0)
    ex isa Expr && ex.head === :call || return nothing
    ex.args[1] === :^ && return begin
        b, n = parameter_polynomial(ex.args[2]), ex.args[3]
        b isa ParameterPolynomial && n isa Real && isinteger(n) && n >= 0 ?
            foldl(multiply, fill(b, Int(n)); init = ParameterPolynomial(Symbol[] => 1.0)) : nothing
    end
    args = map(parameter_polynomial, ex.args[2:end])
    any(isnothing, args) && return nothing
    ex.args[1] === :+ && return foldl(add, args)
    ex.args[1] === :* && return foldl(multiply, args)
    ex.args[1] === :- && return length(args) == 1 ? add(ParameterPolynomial(), args[1], -1.0) : add(args[1], args[2], -1.0)
    nothing
end

number_text(c) = isinteger(c) ? string(Int(c)) : string(c)
function polynomial_text(p)
    isempty(p) && return "0"
    io = IOBuffer()
    for (i, (k, c)) in enumerate(sort!(collect(p); by = kv -> (-length(kv[1]), kv[2] < 0, join(kv[1]))))
        c < 0 ? print(io, "-") : i > 1 && print(io, "+")
        powers = [(n = count(==(s), k); n == 1 ? string(s) : "$s^$n") for s in unique(k)]
        abs(c) == 1 && !isempty(powers) || pushfirst!(powers, number_text(abs(c)))
        print(io, join(powers, "*"))
    end
    String(take!(io))
end

# `s` from the equation p == 0, or nothing where it isn't linear in `s`
function solve_for(p, s)
    any(k -> count(==(s), k) > 1, keys(p)) && return nothing
    a = ParameterPolynomial(filter(!=(s), k) => v for (k, v) in p if s in k)
    b = add(ParameterPolynomial(), ParameterPolynomial(k => v for (k, v) in p if !(s in k)), -1.0)
    isempty(a) && return nothing
    if length(a) == 1                                  # one term: divide its sign into the numerator, cancel a number
        (k, v), = a
        b, a = ParameterPolynomial(l => w / v for (l, w) in b), ParameterPolynomial(k => 1.0)
        isempty(k) && return polynomial_text(b)
    elseif all(<(0), values(a))
        a, b = add(ParameterPolynomial(), a, -1.0), add(ParameterPolynomial(), b, -1.0)
    end
    den = polynomial_text(a)
    (length(b) > 1 ? "($(polynomial_text(b)))" : polynomial_text(b)) * "/" * (occursin(r"[-+*/]", den) ? "($den)" : den)
end

put_in(text, s, value) = replace(text, Regex("(?<![A-Za-z0-9_.])$s(?![A-Za-z0-9_(])") => "($value)")
occurrences(text, s) = count(Regex("(?<![A-Za-z0-9_.])$s(?![A-Za-z0-9_(])"), text)
conjuncts(ex) = ex isa Expr && ex.head === :&& ? [conjuncts(ex.args[1]); conjuncts(ex.args[2])] : Any[ex]
expression_leaves(ex) = ex isa Expr ? sum(expression_leaves, ex.args[2:end]; init = 0) : 1
has_symbol(ex, s) = ex === s || ex isa Expr && any(a -> has_symbol(a, s), ex.args)
in_exponent(ex, s) = ex isa Expr && (ex.head === :call && ex.args[1] === :^ && has_symbol(ex.args[3], s) ||
                                     any(a -> in_exponent(a, s), ex.args))

# the candidates of an equation p == 0 as (not in an exponent, leaves of the new integrand, occurrences in the
# replacement, name, solution), the chosen one first
function candidates(rule, p)
    integrand = Meta.parse(rule.integrand)
    sort!([(!in_exponent(integrand, s), expression_leaves(Meta.parse(put_in(rule.integrand, s, v))),
            occurrences(rule.result, s), string(s), v)
           for s in rule.variables if s !== :x && has_symbol(integrand, s)
           for v in (solve_for(p, s),) if v !== nothing])
end

# the rule with its equations put in, and the eliminated parameters with their values: [(:m, "n-1")]
function eliminate_equalities(rule)
    eliminated = Tuple{Symbol,String}[]
    rule.conditions == "true" && return (; rule..., eliminated)
    for c in conjuncts(Meta.parse(rule.conditions))
        c isa Expr && c.head === :call && c.args[1] === :(==) || continue
        p = parameter_polynomial(Expr(:call, :-, c.args[2], c.args[3]))
        p === nothing && continue
        for (s, v) in eliminated                       # an earlier equation of the same rule
            any(k -> s in k, keys(p)) && error("$(rule.id): two equations share the parameter $s")
        end
        cs = candidates(rule, p)
        isempty(cs) && continue
        s, v = Symbol(cs[1][4]), cs[1][5]
        push!(eliminated, (s, v))
        rule = merge(rule, (integrand = put_in(rule.integrand, s, v), result = put_in(rule.result, s, v)))
    end
    (; rule..., eliminated)
end

# the values with the eliminated parameters calculated from the others, or nothing where that isn't a finite number
function with_eliminated(rule, values)
    isempty(rule.eliminated) && return values
    values = copy(values)
    for (s, v) in rule.eliminated
        bindings = Expr(:block, (Expr(:(=), k, values[k]) for k in rule.variables if haskey(values, k))...)
        value = Core.eval(Main, Expr(:let, bindings, Meta.parse(v)))
        isfinite(value) || return nothing
        values[s] = value
    end
    values
end
