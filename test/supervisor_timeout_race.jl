# A case stopped for its time limit is a timeout, even when the worker writes its own row in the instant between the
# signals: on a timeout the supervisor sent SIGTERM to the worker's group and to its subprocesses together; the
# subprocess died at once, Julia's handling of SIGTERM in the worker took longer, and the worker recorded "error"
# (the system gave no answer), which the supervisor then kept (mathilda, bench H case 17, 2026-12-09).
#
#   julia test/supervisor_timeout_race.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "supervise.jl"))
@testset "a case stopped for its time limit is a timeout" begin
    mktempdir() do dir
        out = joinpath(dir, "race.tsv")
        withenv("BENCH_RESUME" => "0") do
            supervise(@__DIR__, joinpath(@__DIR__, "fake_timeout_worker.jl"), "H_osr", "mock", out, 2.0, String[])
        end
        r = only(read_records(out))
        @test r.status == "timeout"
    end
end
