# Special functions of the integrands of bench F that SpecialFunctions.jl lacks, or has for real arguments only, at
# real and complex arguments (included in Mapleish.Fns, the system-neutral side of the check). Without them the
# integrand has no value at any point, and no answer of any system can be verified (bench F cases 613 to 615, 618 to
# 624 and 631 to 636 until this file).
#
# Principal branches, with the values Maple, Mathematica and mpmath take on a cut, whatever the sign of a zero imaginary
# part (Mapleish makes it +0.0):
#   polylog(n, z)   cut [1, oo), the value from below: polylog(2, 2) = 2.467... - 2.177...im
#   Ei(z)           cut (-oo, 0], the real value there (Ei(-1) = -0.219...)
#   Ci(z), Chi(z)   cut (-oo, 0], the value from above: Ci(-1) = 0.337... + pi*im
#   LambertW(z)     cut (-oo, -1/e), the value from above: LambertW(-1) = -0.318... + 1.337...im
# FresnelC, FresnelS (with pi/2 t^2 in the integrand), Si and Shi are entire.
# Reference values to 30 digits: test/special_functions.tsv, written by tools/special_reference.py with mpmath.

import SpecialFunctions
const EULER = 0.5772156649015328606
onaxis(z) = iszero(imag(z))

# ---- the polylogarithm, of integer order n >= 0 ----------------------------
polylog(n::Number, z::Number) = (isreal(n) && isinteger(real(n)) && real(n) >= 0) ?
    polylog(Int(real(n)), ComplexF64(z)) : error("polylog: order $n not evaluated")
function polylog(n::Int, z::ComplexF64)
    n >= 0 || error("polylog: order $n not evaluated")
    isfinite(z) || return complex(NaN, NaN)
    n == 0 && return z / (1 - z)
    if n == 1
        return onaxis(z) && real(z) > 1 ? complex(-log(real(z) - 1), -Float64(pi)) : -log(1 - z)
    end
    iszero(z) && return z
    z == 1 && return complex(SpecialFunctions.zeta(Float64(n)))
    r = abs(z)
    if r <= 0.5                                         # the defining series
        s = zero(z); p = one(z)
        for k in 1:60
            p *= z
            s += p / Float64(k)^n
        end
        return s
    elseif r >= 2                                       # inversion: Li_n(z) + (-1)^n Li_n(1/z) = -(2 pi i)^n/n! B_n(...)
        # log(-z), on the cut from below: z = x - i0, -z = -x + i0
        l = onaxis(z) && real(z) > 0 ? complex(log(real(z)), Float64(pi)) : log(-z)
        s = zero(z)                                     # -sum over even j of 2 eta(j) l^(n-j)/(n-j)!, eta(0) = 1/2
        for j in 0:2:n
            eta = j == 0 ? 0.5 : (1 - 2.0^(1 - j)) * SpecialFunctions.zeta(Float64(j))
            s -= 2eta * l^(n - j) / factorial(n - j)
        end
        return s - (-1)^n * polylog(n, 1 / z)
    end
    # near the unit circle: the expansion in mu = log z, |mu| < 2 pi
    mu = log(z)
    lm = onaxis(mu) && real(mu) > 0 ? complex(log(real(mu)), Float64(pi)) : log(-mu)      # on the cut from below
    s = zero(z); p = one(z)                             # p = mu^k/k!
    for k in 0:80
        s += k == n - 1 ? p * (sum(1 / j for j in 1:n-1) - lm) : p * SpecialFunctions.zeta(Float64(n - k))
        p *= mu / (k + 1)
    end
    s
end

# ---- exponential, sine and cosine integrals --------------------------------
# E_1 with the value on its cut taken from the side `side` (+1 above, -1 below)
function e1(z::ComplexF64, side::Int)
    onaxis(z) || return ComplexF64(SpecialFunctions.expint(z))
    x = real(z)
    x > 0 ? complex(SpecialFunctions.expint(x)) : complex(-SpecialFunctions.expinti(-x), -side * Float64(pi))
end
function expinti(z0::Number)
    z = ComplexF64(z0)
    onaxis(z) && return complex(SpecialFunctions.expinti(real(z)))
    -e1(-z, 1) + im * pi * sign(imag(z))
end
const SMALL = 4.0                                       # the series up to here (a digit lost at most), E_1 beyond
function sinint(z0::Number)
    z = ComplexF64(z0)
    if abs(z) <= SMALL
        s = z; t = z                                    # t = (-1)^k z^(2k+1)/(2k+1)!
        for k in 1:25
            t *= -z^2 / ((2k) * (2k + 1))
            s += t / (2k + 1)
        end
        return s
    end
    real(z) < 0 && return -sinint(-z)
    (e1(im * z, 1) - e1(-im * z, -1)) / 2im + pi / 2
end
# Ci(z) - log(z) - gamma, an even entire function
function cin(z::ComplexF64)
    if abs(z) <= SMALL
        s = zero(z); t = one(z)                         # t = (-1)^k z^(2k)/(2k)!
        for k in 1:25
            t *= -z^2 / ((2k - 1) * (2k))
            s += t / (2k)
        end
        return s
    end
    real(z) < 0 && return cin(-z)
    -(e1(im * z, 1) + e1(-im * z, -1)) / 2 - log(z) - EULER
end
principal(z) = onaxis(z) ? complex(real(z), 0.0) : z     # log of a negative real is + pi*im
cosint(z0::Number) = (z = principal(ComplexF64(z0)); log(z) + EULER + cin(z))
sinhint(z0::Number) = -im * sinint(im * ComplexF64(z0))
coshint(z0::Number) = (z = principal(ComplexF64(z0)); log(z) + EULER + cin(im * z))

# ---- Fresnel integrals, by the error function of a complex argument --------
function fresnel_series(z, first, den)                  # C: z, 1; S: pi z^3/6, 3
    s = first; t = first * den
    for k in 1:12
        t *= -(pi / 2 * z^2)^2 / (den == 1 ? (2k - 1) * (2k) : (2k) * (2k + 1))
        s += t / (4k + den)
    end
    s
end
fresnel_erf(z) = (SpecialFunctions.erf((1 + im) * sqrt(pi) / 2 * z), SpecialFunctions.erf((1 - im) * sqrt(pi) / 2 * z))
function FresnelC(z0::Number)
    z = ComplexF64(z0)
    abs(z) <= 1 && return fresnel_series(z, z, 1)
    p, q = fresnel_erf(z)
    (1 - im) / 4 * (p + im * q)
end
function FresnelS(z0::Number)
    z = ComplexF64(z0)
    abs(z) <= 1 && return fresnel_series(z, pi / 6 * z^3, 3)
    p, q = fresnel_erf(z)
    (1 + im) / 4 * (p - im * q)
end

# ---- the principal branch of Lambert's W -----------------------------------
function lambertw(z0::Number)
    z = principal(ComplexF64(z0))
    iszero(z) && return z
    isfinite(z) || return complex(NaN, NaN)
    d = z + exp(-1.0)
    w = if abs(d) < 1                                   # about the branch point -1/e
        p = sqrt(2 * exp(1.0) * d)
        -1 + p - p^2 / 3 + 11p^3 / 72
    elseif abs(z) < 3
        log(1 + z)
    else
        l = log(z)
        l - log(l)
    end
    for _ in 1:50                                       # Halley's iteration
        ew = exp(w); f = w * ew - z
        iszero(f) && return w
        w == -1 && return w
        dw = f / (ew * (w + 1) - (w + 2) * f / (2w + 2))
        w -= dw
        abs(dw) <= 1e-15 * abs(w) && return w
    end
    abs(w * exp(w) - z) <= 1e-12 * abs(z) ? w : complex(NaN, NaN)
end
