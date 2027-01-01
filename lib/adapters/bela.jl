# Bela (the Python package sympy-bela, written in Rust) offers SymPy's interface: with BELA_AUTO=1 in the environment,
# `import sympy` in Python gives Bela. It is driven by SymPy's adapter, unchanged, through SymPyPythonCall.jl, from the same
# Julia environment (envs/sympy); only what Bela has and SymPy does not is added below.
#
# Python with Bela: the interpreter of JULIA_PYTHONCALL_EXE, as for SymPy (both packages can be installed in it), or
# the one of BENCH_BELA_PYTHON, for a Bela in an environment of its own.
ENV["BELA_AUTO"] = "1"                                  # read when Python starts, by `using SymPyPythonCall`
if !isempty(get(ENV, "BENCH_BELA_PYTHON", ""))
    ENV["JULIA_PYTHONCALL_EXE"] = ENV["BENCH_BELA_PYTHON"]
    ENV["JULIA_CONDAPKG_BACKEND"] = "Null"
end
const SYMPY_INTERFACE_OF = "Bela"
include(joinpath(@__DIR__, "sympy.jl"))

# SymPy itself must never be measured under Bela's name
PyC.pyconvert(String, S.o.__file__) |> f -> occursin("sympy_bela", f) ||
    error("`import sympy` gave $f, not Bela: install sympy-bela in the Python of JULIA_PYTHONCALL_EXE or BENCH_BELA_PYTHON")

# the Z-transform, which SymPy does not have
ZTRANS(f, n, z) = Sym(PyC.pyimport("sympy_bela.integrals.transforms").z_transform(f.o, n.o, z.o; noconds = true))
OPS[:ztrans] = ZTRANS

VERSIONS() = ["Bela" => PyC.pyconvert(String, PyC.pyimport("importlib.metadata").version("sympy-bela")),
              "SymPyPythonCall" => string(pkgversion(SymPyPythonCall))]
