#!/usr/bin/env python3
"""Reference values of lib/special_functions.jl, with mpmath at 50 digits.

    python3 tools/special_reference.py > test/special_functions.tsv

Points: real ones on both sides of each cut and on it, complex ones in the four quadrants, just above and just below
the real axis, on the imaginary axis, and near the branch points; the polylogarithm at the orders 0 to 6 (the integrands
of bench F have order 2, their references orders 2 to 6).
"""
import mpmath as mp

mp.mp.dps = 50
REAL = ["-30", "-7.5", "-3.7", "-2", "-1", "-0.5", "-0.3", "-0.01", "0.01", "0.3", "0.5", "0.95", "1", "1.05", "1.9", "2", "3.7",
        "4.5", "12", "30"]
COMPLEX = [(a, b) for a in ("-12", "-3.7", "-1.2", "-0.4", "0", "0.4", "0.9", "1.2", "3.7", "12") for b in ("-5", "-0.6", "0.6", "5")]
COMPLEX += [(a, b) for a in ("-5", "-2", "-0.36", "0.99", "1.5", "2.5", "6") for b in ("-1e-9", "1e-9")]
POINTS = [(r, "0") for r in REAL] + COMPLEX


def show(v):
    return mp.nstr(v, 30, min_fixed=0, max_fixed=0) if v else "0.0"


def fresnel_ok(z):
    return abs(z) < 8          # beyond, exp(pi/2 |z|^2) overflows Float64 off the axis


FUNCTIONS = [("Ei", lambda z: mp.ei(z), None), ("Si", mp.si, None), ("Ci", mp.ci, None), ("Shi", mp.shi, None),
             ("Chi", mp.chi, None), ("FresnelC", mp.fresnelc, fresnel_ok), ("FresnelS", mp.fresnels, fresnel_ok),
             ("LambertW", mp.lambertw, None)]
FUNCTIONS += [(f"polylog{n}", (lambda z, n=n: mp.polylog(n, z)), (lambda z: z != 1) if n < 2 else None) for n in range(7)]

print(f"# written by tools/special_reference.py, mpmath {mp.__version__}, {mp.mp.dps} digits")
print("function\tre_z\tim_z\tre\tim")
for name, f, ok in FUNCTIONS:
    for a, b in POINTS:
        # the point is the Float64 the test reads
        z = mp.mpf(float(a)) if b == "0" else mp.mpc(float(a), float(b))
        if ok and not ok(z):
            continue
        v = mp.mpc(f(z))
        print(name, a, b, show(v.real), show(v.imag), sep="\t")
