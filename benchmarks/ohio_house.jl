include("common.jl")
using SHA

const OHIO_STATE_POP = 11_799_448
const OHIO_STATE_SEATS = 99
const OHIO_IDEAL = OHIO_STATE_POP // OHIO_STATE_SEATS
const OHIO_MIN = ceil(Int, (95 // 100) * OHIO_IDEAL)
const OHIO_MAX = floor(Int, (105 // 100) * OHIO_IDEAL)
const OHIO_RESIDUAL = (nodes=6830, edges=18_573, seats=88, population=10_484_642,
                       large=20, small=64)

function parse_ohio_graph(raw)
    get(raw, "directed", nothing) === false && get(raw, "multigraph", nothing) === false ||
        throw(ArgumentError("expected undirected, simple adjacency JSON"))
    nodes, adjacency = raw["nodes"], raw["adjacency"]
    n = length(nodes)
    length(adjacency) == n || throw(ArgumentError("expected one adjacency row per node"))
    ids = Int[]
    populations = Int[]
    counties = String[]
    for node in nodes
        id, pop, county = node["id"], node["POP20"], node["COUNTY"]
        id isa Integer && !(id isa Bool) || throw(ArgumentError("noninteger quotient ID"))
        pop isa Integer && !(pop isa Bool) && pop >= 0 ||
            throw(ArgumentError("invalid population for quotient ID $id"))
        county isa AbstractString && !isempty(county) ||
            throw(ArgumentError("invalid county for quotient ID $id"))
        push!(ids, id)
        push!(populations, pop)
        push!(counties, county)
    end
    ids == collect(0:(n - 1)) ||
        throw(ArgumentError("expected canonical zero-based node IDs in adjacency-row order"))
    graph = SimpleGraph(n)
    directed_edges = Set{Tuple{Int,Int}}()
    for (u, row) in enumerate(adjacency), entry in row
        id = entry["id"]
        id isa Integer && !(id isa Bool) && 0 <= id < n ||
            throw(ArgumentError("invalid adjacency ID for quotient ID $(u - 1)"))
        v = Int(id) + 1
        (u == v || (u, v) in directed_edges) &&
            throw(ArgumentError("loop or duplicate adjacency at quotient IDs $(u - 1) and $id"))
        push!(directed_edges, (u, v))
        u < v && add_edge!(graph, u, v)
    end
    all(edge -> reverse(edge) in directed_edges, directed_edges) ||
        throw(ArgumentError("asymmetric adjacency"))
    return (; graph, ids, populations, counties)
end

function ohio_county_rules(counties, populations)
    totals = Dict{String,Int}()
    for (c, p) in zip(counties, populations)
        totals[c] = get(totals, c, 0) + p
    end
    rules = Dict{String,RegionConstraint}()
    large = small = 0
    for (c, p) in totals
        if 100 * p > 105 * OHIO_IDEAL
            rules[c] = RegionConstraint(min_internal=floor(Int, p / OHIO_IDEAL), max_crossing=1)
            large += 1
        elseif 100 * p < 95 * OHIO_IDEAL
            rules[c] = RegionConstraint(max_touching=2)
            small += 1
        else
            throw(ArgumentError("unexpected unpeeled near-ideal county: $c"))
        end
    end
    return rules, large, small
end

function load_ohio_residual(path; omega=1.0)
    bytes = read(path)
    digest = bytes2hex(sha256(bytes))
    input = parse_ohio_graph(JSON.parse(String(bytes)))
    spec = OHIO_RESIDUAL
    nv(input.graph) == spec.nodes && ne(input.graph) == spec.edges &&
        sum(input.populations) == spec.population ||
        throw(ArgumentError("graph size or population does not match the Ohio House residual benchmark"))
    rules, large, small = ohio_county_rules(input.counties, input.populations)
    (large, small) == (spec.large, spec.small) ||
        throw(ArgumentError("county categories do not match the Ohio House residual benchmark"))
    problem = PartitionProblem(input.graph, input.populations, spec.seats;
        min_pop=OHIO_MIN, max_pop=OHIO_MAX, region_ids=input.counties, region_constraints=rules,
        conductance=county_conductance(input.counties, omega))
    return (; problem, ids=input.ids, sha256=digest)
end

function validation_metadata(report)
    isnothing(report) && return nothing
    return Dict(
        "assignment_valid" => report.assignment_valid,
        "balanced" => report.balanced,
        "region_feasible" => report.region_feasible,
        "district_populations" => report.district_populations,
        "district_sizes" => report.district_sizes,
        "population_ok" => collect(report.population_ok),
        "contiguous" => collect(report.contiguous),
        "county_counts" => Dict(c => fields_dict(n) for (c, n) in report.region_counts),
        "county_violations" => Dict(c => fields_dict(n) for (c, n) in report.region_violations),
    )
end

function write_ohio_result(out, input, result, settings, seed, construction_seconds; start_ns=nothing)
    path = abspath(out)
    ispath(path) && throw(ArgumentError("output path already exists: $path"))
    parent = mkpath(dirname(path))
    metrics = run_metrics(result)
    merge!(metrics, Dict(
        "seed" => string(seed),
        "graph_sha256" => input.sha256,
        "region" => "residual",
        "method" => string(settings.method),
        "omega" => settings.omega,
        "configuration" => fields_dict(result.config),
        "julia_version" => string(result.julia_version),
        "rng_type" => string(result.rng_type),
        "package_version" => string(pkgversion(PolyaCut)),
        "provenance" => Dict("initializer" => "PolyaCut", "used_enacted_assignment" => false),
        "population_bounds" => [input.problem.min_pop, input.problem.max_pop],
        "districts" => input.problem.districts,
        "validation" => validation_metadata(result.validation),
        "construction_seconds_including_graph_load" => construction_seconds,
        "time_to_export_balanced" => nothing,
        "bud_annealing_seconds" => nothing,
        "certified_initialization_seconds" => nothing,
    ))
    mktempdir(parent) do stage
        if !isnothing(result.assignment)
            open(joinpath(stage, "assignment.tsv"), "w") do io
                println(io, "quotient_id\tdistrict")
                for (id, d) in zip(input.ids, result.assignment)
                    println(io, id, '\t', d)
                end
            end
            write_json(joinpath(stage, "assignment.json"),
                       Dict(string(id) => d for (id, d) in zip(input.ids, result.assignment)))
            if !isnothing(start_ns)
                metrics["time_to_export_balanced"] = (time_ns() - start_ns) / 1e9
            end
        end
        write_json(joinpath(stage, "result.json"), metrics)
        mv(stage, path)
    end
    return nothing
end

function benchmark_settings(options)
    base_seed = parse(UInt64, get(options, "--seed", "1"))
    if haskey(options, "--task")
        any(haskey(options, key) for key in ("--method", "--alpha", "--omega")) &&
            throw(ArgumentError("--task selects method, alpha, and omega"))
        matrix = benchmark_matrix()
        task = parse(Int, options["--task"])
        task > 0 || throw(ArgumentError("--task must be positive"))
        seed_index, row = divrem(task - 1, length(matrix))
        return matrix[row + 1], Base.checked_add(base_seed, UInt64(seed_index))
    end
    settings = (
        method=Symbol(get(options, "--method", "hierarchical_polyacut")),
        alpha=parse(Float64, get(options, "--alpha", "2")),
        omega=parse(Float64, get(options, "--omega", "1")),
    )
    return settings, base_seed
end

function run_ohio_benchmark(graph, output, settings, seed, config)
    ispath(output) && throw(ArgumentError("output path already exists: $output"))
    start = time_ns()
    input = load_ohio_residual(graph; omega=settings.omega)
    result = polyacut(Xoshiro(seed), input.problem, config)
    write_ohio_result(output, input, result, settings, seed, (time_ns() - start) / 1e9; start_ns=start)
    println(result.status, " (", result.termination, ") → ", abspath(output))
    return nothing
end

function ohio_main(args=ARGS)
    if args == ["--help"]
        println("""
        julia --project=benchmarks benchmarks/ohio_house.jl --graph PATH --out DIR
            [--method baseline|weighted_recursive|weighted_polyacut|hierarchical_polyacut]
            [--seed N] [--alpha A] [--omega W] [--mode soft|strict] [--temperature T]
            [--max-seconds N] [--max-restarts N] [--max-backtracks N] [--max-backtracks-per-attempt N]
            [--target-regional-violation N]
            [--max-tree-draws N] [--max-tree-steps N] [--max-cut-evaluations N] [--trees-per-block N] [--cuts-per-tree N]
        Use --task N instead of method/alpha/omega to select an SGE matrix task.
        Use --matrix-size alone to print the number of configurations per seed.
        """)
        return
    elseif args == ["--matrix-size"]
        println(length(benchmark_matrix()))
        return
    end
    options = cli_args(args, ("--graph", "--out", "--method", "--task", "--seed", "--alpha",
        "--omega", "--mode", "--temperature", "--max-seconds", "--max-restarts", "--max-backtracks",
        "--max-backtracks-per-attempt", "--max-tree-draws", "--max-tree-steps", "--max-cut-evaluations",
        "--trees-per-block", "--cuts-per-tree", "--target-regional-violation"))
    settings, seed = benchmark_settings(options)
    config = method_config(settings.method; alpha=settings.alpha, config_options(options)...)
    return run_ohio_benchmark(required_arg(options, "--graph"), required_arg(options, "--out"),
                              settings, seed, config)
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    ohio_main()
end
