# Run every bench and regenerate the tables.
#
#   julia benchmark/run_all.jl [A|B|C|D ...]
#
# Environment variables:
#   BENCH_TIMEOUT_B, BENCH_TIMEOUT_D   per-case limit in seconds (default 120)
#   BENCH_TIMEOUT_A_INTERFACES         per-case limit for A-interfaces (default 120)
#   BENCH_TIMEOUT_C                    per-case limit for integer factorisation (default 600)
#   BENCH_TIMEOUT_E                    per-case limit for the problem suite (default 60)
#   BENCH_SKIP_INSTANTIATE=1           do not call Pkg.instantiate on the environments
#   BENCH_HOST                         name of this host in results/<host>/ and in machine.txt (default: the
#                                      hostname); give a neutral name to a machine that is to be published
#   BENCH_ALLOW_DIRTY=1                run from a tree with uncommitted changes (the run is then marked -dirty)
#   BENCH_RUN_ID                       identifier of the run (default: <date>_<host>, generated here)
#   BENCH_RESUME=1                     keep the existing results files and resume each one after its last case
#   BENCH_MEM_LIMIT_GIB                resident memory a case's worker tree may reach before it is stopped (default 5)
#   BENCH_VERIFY_INTEGRALS=0           disable symbolic self-checks in F and H (enabled by default under supervisor)
#   BENCH_VERIFY_TIMEOUT               symbolic check limit in seconds (default 60, independent of answer time)
#   BENCH_G_SYSTEMS                   comma-separated G systems (default: all)
#   BENCH_INTEGRATION_SYSTEMS         comma-separated F and H systems (default: all)
#   BENCH_I_SYSTEMS                   comma-separated I systems (default: all)
#   BENCH_BD_SYSTEMS                  comma-separated B and D systems (default: all)
#   JULIA_CONDAPKG_BACKEND / JULIA_PYTHONCALL_EXE  forwarded to the SymPy environment
#   BENCH_BELA_PYTHON                  Python interpreter with Bela, if not that of JULIA_PYTHONCALL_EXE
#
# Each bench/system pair runs in its own process under lib/supervise.jl, with
# one Julia thread, from the environment benchmark/envs/<system>. The results
# go to results/<host>/<bench>_<system>.tsv with machine.txt next to them.

import Pkg

const ROOT = @__DIR__
include(joinpath(ROOT, "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "G_groebner", "systems.jl"))
include(joinpath(@__DIR__, "lib", "integration_systems.jl"))
const JULIA = Base.julia_cmd()

# a run must be identifiable: the harness commit goes into machine.txt and every record carries the run id
let gi = git_info()
    if gi.dirty && get(ENV, "BENCH_ALLOW_DIRTY", "0") != "1"
        error("the working tree has uncommitted changes outside results/, so the run could not be identified by a commit; " *
              "commit them, or set BENCH_ALLOW_DIRTY=1 to run anyway (the run id is then marked -dirty):\n" * gi.dirty_files)
    end
end
ENV["BENCH_RUN_ID"] = run_id()
const RESULTS = results_dir()
println("[run_all] run ", ENV["BENCH_RUN_ID"], " -> ", RESULTS)

envs = Dict("giac" => joinpath(ROOT, "envs", "giac"),
            "symbolics" => joinpath(ROOT, "envs", "symbolics"),
            "sympy" => joinpath(ROOT, "envs", "sympy"),
            "bela" => joinpath(ROOT, "envs", "sympy"),      # SymPy's interface: the same Julia environment
            "symj" => joinpath(ROOT, "envs", "symj"),
            "intfactor" => joinpath(ROOT, "envs", "intfactor"),
            "groebner" => joinpath(ROOT, "envs", "groebner"),
            "msolve" => joinpath(ROOT, "envs", "msolve"),
            "maxima" => joinpath(ROOT, "envs", "subprocess"),
            "fricas" => joinpath(ROOT, "envs", "subprocess"),
            "sage_giac" => joinpath(ROOT, "envs", "subprocess"), "sage_maxima" => joinpath(ROOT, "envs", "subprocess"),
            "sage_fricas" => joinpath(ROOT, "envs", "subprocess"), "sage_sympy" => joinpath(ROOT, "envs", "subprocess"),
            "sage_singular" => joinpath(ROOT, "envs", "subprocess"), "macaulay2" => joinpath(ROOT, "envs", "subprocess"),
            "grobx" => joinpath(ROOT, "envs", "subprocess"),
            "symengine" => joinpath(ROOT, "envs", "symengine"),
            "computeengine" => joinpath(ROOT, "envs", "subprocess"),
            "rssn" => joinpath(ROOT, "envs", "rssn"),
            "mathilda" => joinpath(ROOT, "envs", "subprocess"))

benches = isempty(ARGS) ? ["A", "A-interfaces", "B", "C", "D", "E", "F", "G", "H", "I", "J"] : ARGS
tB = get(ENV, "BENCH_TIMEOUT_B", "120")
tAinterfaces = get(ENV, "BENCH_TIMEOUT_A_INTERFACES", "120")
tD = get(ENV, "BENCH_TIMEOUT_D", "120")
tC = get(ENV, "BENCH_TIMEOUT_C", "600")
tE = get(ENV, "BENCH_TIMEOUT_E", "60")
tG = get(ENV, "BENCH_TIMEOUT_G", "300")
tF = get(ENV, "BENCH_TIMEOUT_F", "30")
tH = get(ENV, "BENCH_TIMEOUT_H", "30")
tI = get(ENV, "BENCH_TIMEOUT_I", "300")

if get(ENV, "BENCH_SKIP_INSTANTIATE", "0") != "1"
    for (k, dir) in envs
        println("[run_all] instantiating $dir")
        run(`$JULIA --startup-file=no --project=$dir -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'`)
    end
end

const RESUME = get(ENV, "BENCH_RESUME", "0") == "1"
const G_SYSTEMS_TO_RUN = selected_g_systems(get(ENV, "BENCH_G_SYSTEMS", ""))
const INTEGRATION_SYSTEMS_TO_RUN = selected_integration_systems(get(ENV, "BENCH_INTEGRATION_SYSTEMS", ""))
const SCALE_SYSTEMS_TO_RUN = selected_scale_systems(get(ENV, "BENCH_I_SYSTEMS", ""))
const BD_SYSTEMS_TO_RUN = selected_bd_systems(get(ENV, "BENCH_BD_SYSTEMS", ""))
supervise(env, worker, bench, system, out, timeout) =
    run(`$JULIA --startup-file=no -t 1 $(joinpath(ROOT, "lib", "supervise.jl")) $env $worker $bench $system $out $timeout`)
function fresh(out)
    if !RESUME && isfile(out)
        error("refusing to replace existing results $out; choose a new BENCH_HOST or explicitly resume a compatible run")
    end
    true
end

for b in benches
    if b == "A"
        out = joinpath(RESULTS, "A_ffi_giac.tsv")
        isfile(out) && error("bench A cannot resume an existing result file; choose a new BENCH_HOST")
        run(`$JULIA --startup-file=no -t 1 --project=$(envs["giac"]) $(joinpath(ROOT, "A_ffi", "run.jl")) $out`)
    elseif b == "A-interfaces"
        for sys in ("giac", "symbolics", "sympy", "bela", "symj", "symengine", "maxima", "fricas")
            out = joinpath(RESULTS, "A_interfaces_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "A_interfaces", sys, out, tAinterfaces)
        end
    elseif b in ("B", "D", "E")
        bench = b == "B" ? "B_cas" : b == "D" ? "D_coverage" : "E_suite"
        # E has task files for five systems; SymEngine participates in B and D.
        systems = b == "E" ? ("giac", "symbolics", "sympy", "bela", "symj") : BD_SYSTEMS_TO_RUN
        for sys in systems
            out = joinpath(RESULTS, "$(bench)_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), bench, sys, out, b == "B" ? tB : b == "D" ? tD : tE)
        end
    elseif b == "F"
        for sys in INTEGRATION_SYSTEMS_TO_RUN
            out = joinpath(RESULTS, "F_integration_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "F_integration", sys, out, tF)
        end
    elseif b == "I"
        for sys in SCALE_SYSTEMS_TO_RUN
            out = joinpath(RESULTS, "I_scale_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "I_scale", sys, out, tI)
        end
    elseif b == "H"
        for sys in INTEGRATION_SYSTEMS_TO_RUN
            out = joinpath(RESULTS, "H_osr_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "H_osr", sys, out, tH)
        end
    elseif b == "J"
        for sys in ("msolve", "giac", "sage_singular")
            out = joinpath(RESULTS, "J_rur_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "J_rur", sys, out, tG)
        end
    elseif b == "G-hard"
        # Separate output and pass: never replace or extend the base-tier TSV.
        withenv("BENCH_G_HARD" => "1", "BENCH_START_INDEX" => "33",
                "BENCH_CASE_BUDGETS" => "33:600,34:3600,35:600,36:600,37:600") do
            for sys in G_SYSTEMS_TO_RUN
                out = joinpath(RESULTS, "G_groebner_hard_$(sys).tsv")
                fresh(out)
                supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "G_groebner", sys, out, "3600")
            end
        end
    elseif b == "G"
        for sys in G_SYSTEMS_TO_RUN
            out = joinpath(RESULTS, "G_groebner_$(sys).tsv")
            fresh(out)
            supervise(envs[sys], joinpath(ROOT, "lib", "worker.jl"), "G_groebner", sys, out, tG)
        end
    elseif b == "C"
        for sys in ("giac", "primes", "pari")
            out = joinpath(RESULTS, "C_ifactor_$(sys).tsv")
            fresh(out)
            supervise(envs["intfactor"], joinpath(ROOT, "C_ifactor", "worker.jl"), "C_ifactor", sys, out, tC)
        end
    else
        error("unknown bench $b")
    end
end

run(`$JULIA --startup-file=no $(joinpath(ROOT, "make_tables.jl"))`)
