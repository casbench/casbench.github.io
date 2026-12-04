# The history row of a results file takes the date of its own run. The hard tier of bench G writes machine blocks with
# the same bench and system as the base tier; before 2026-12-04 the last block of the pair dated every file, so
# publishing the hard tier re-dated the base-tier files (a second row for a run that did not happen) and gave the hard
# tier rows named after its summary files.
#
#   julia test/history_runs.jl
using Test, Printf
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon

root = mktempdir()   # top level, not a function: the included file defines functions called just after
host = joinpath(root, "h1")
mkpath(host)
# the worker writes the label, the supervisor (a timeout) the key: the hard-tier file below has only the key
rec(system, case, idx, status, run) = Record("G_groebner", system, idx, case, "groebner", status, 1.0, 0.5, "", "sha=ab", "", 0.5, "", 1.0, run)
for i in 1:3
    append_record(joinpath(host, "G_groebner_giac.tsv"), rec("Giac.jl", "base $i", i, "verified", "run_base"))
end
append_record(joinpath(host, "G_groebner_hard_giac_summary.tsv"), rec("giac", "hard 1", 33, "timeout", "run_hard"))
write(joinpath(host, "machine.txt"), """
# 2026-11-26 23:00:00
run_id\trun_base
bench\tG_groebner
system\tGiac.jl
Giac.jl\t0.14.3

# 2026-11-29 11:41:17
run_id\trun_hard
bench\tG_groebner
system\tGiac.jl
Giac.jl\t0.14.3
""")
const RESULTS_ROOT = root
const HISTORY_NO_RUN = true
include(joinpath(@__DIR__, "..", "make_tables_history.jl"))
update_history()
rows = [split(l, '\t') for l in readlines(joinpath(root, "history.tsv"))[2:end]]
@testset "each file is dated by its own run" begin
    @test sort([(r[1], r[4], r[5]) for r in rows]) ==
          [("2026-11-26 23:00:00", "giac", "3"), ("2026-11-29 11:41:17", "hard_giac", "1")]
end
