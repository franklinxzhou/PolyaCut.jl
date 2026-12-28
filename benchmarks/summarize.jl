using JSON

function reports(path)
    if isdir(path)
        return [JSON.parsefile(joinpath(root, "result.json")) for (root, _, files) in walkdir(path)
                if "result.json" in files]
    end
    data = JSON.parsefile(path)
    return data isa AbstractVector ? data : [data]
end

function summarize(paths)
    groups = Dict{Tuple,Vector{Dict{String,Any}}}()
    for path in paths, run in reports(path)
        graph = get(run, "graph_sha256", get(run, "fixture", "unknown"))
        key = (graph, run["method"], run["configuration"]["alpha"], run["omega"])
        push!(get!(() -> Dict{String,Any}[], groups, key), run)
    end
    isempty(groups) && throw(ArgumentError("no benchmark results found"))
    println("graph\tmethod\talpha\tomega\truns\tbalanced_rate\tfeasible_rate",
            "\tmean_seconds_to_balanced\tmean_seconds_to_feasible\tmean_first_violation",
            "\tmean_bud_seconds\tmean_certified_seconds")
    for (key, runs) in sort!(collect(groups); by=first)
        fraction(field) = count(r -> r[field], runs) / length(runs)
        average(values) = isempty(values) ? "NA" : sum(values) / length(values)
        metric(field) = average([r[field] for r in runs if get(r, field, nothing) !== nothing])
        first_violations = [sum(r["first_balanced"][field] for field in ("packing", "crossing", "touching"))
                            for r in runs if r["first_balanced"] !== nothing]
        println(join((key..., length(runs), fraction("balanced"), fraction("region_feasible"),
                      metric("time_to_first_balanced"), metric("time_to_first_feasible"),
                      average(first_violations), metric("bud_annealing_seconds"),
                      metric("certified_initialization_seconds")), '\t'))
    end
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    isempty(ARGS) && error("usage: summarize.jl RESULT_FILE_OR_DIRECTORY [...]")
    summarize(ARGS)
end
