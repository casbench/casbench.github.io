# The rows of benches F and H by what can be an answer to them (included by make_tables.jl after F and H): a formula, the
# statement that there is no elementary antiderivative, or nothing yet (lib/nonelementary.jl).
include(joinpath(@__DIR__, "lib", "nonelementary.jl"))

function make_kinds(bench, title, systems, label)
    data = [(s, [r for r in read_records(joinpath(RESULTS, "$(bench)_$(s).tsv")) if r.idx > 0]) for s in systems]
    filter!(d -> !isempty(d[2]), data)
    isempty(data) && return
    rows = nonelementary_rows(bench)
    kind(row) = haskey(rows, row) ? rows[row].basis : "formula"
    ids = unique(nonelementary_row(r.case) for (_, recs) in data for r in recs)
    n(b) = count(i -> kind(i) == b, ids)
    nformula, nproved, nfricas, nopen = n("formula"), n("proved"), n("FriCAS"), n("open")
    println(md, "## $title: rows by kind of answer\n")
    println(md, "A formula is known for $nformula rows. $(nproved + nfricas) rows have no elementary antiderivative, and a system's ",
            "documented statement of that is a correct answer, as is a formula in other functions (basis: a proof for $nproved, ",
            "FriCAS's statement alone for $nfricas). $nopen rows are open and count for nobody until they are settled.\n")
    println(md, "| system | formula known ($nformula) | no elementary antiderivative ($(nproved + nfricas)) | of these on FriCAS's word alone | correct of $(nformula + nproved + nfricas) |\n|---|---|---|---|---|")
    for (s, recs) in data
        right(r, bases) = r.status in ("verified", "verified_numeric", "verified_nonelementary") && kind(nonelementary_row(r.case)) in bases
        c(bases...) = count(r -> right(r, bases), recs)
        println(md, "| ", label[s], " | ", c("formula"), " | ", c("proved", "FriCAS"), " | ",
                count(r -> r.status == "verified_nonelementary" && right(r, ("FriCAS",)), recs), " | ", c("formula", "proved", "FriCAS"), " |")
    end
    println(md)
end

make_kinds("F_integration", "F", F_SYSTEMS, F_LABEL)
make_kinds("H_osr", "H", H_SYSTEMS, H_LABEL)
