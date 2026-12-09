# A worker whose case runs a subprocess past the case budget; when the subprocess dies it records an error at once,
# as an adapter does when its system gives no answer (test/supervisor_timeout_race.jl).
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
bench, system, out, start, progress = ARGS[1:5]
parse(Int, start) > 1 && exit(0)
write(progress, "1\tcase")
try
    run(`sleep 100`)
catch
    append_record(out, Record(bench, system, 1, "case", "integrate_text", "error", NaN, NaN, "", "no answer"))
end
