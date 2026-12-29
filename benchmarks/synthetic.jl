include("common.jl")

function synthetic_graph(fixture)
    if fixture == "crossings"
        counties = vcat(fill("west", 3), fill("core", 7), fill("east", 3))
        rules = Dict("core" => RegionConstraint(min_internal=2, max_crossing=1),
                     "west" => RegionConstraint(max_touching=2),
                     "east" => RegionConstraint(max_touching=2))
        return path_graph(13), counties, rules, 6, 2, 3
    elseif fixture == "grid"
        width, height = 8, 6
        graph = SimpleGraph(width * height)
        for row in 1:height, col in 1:width
            v = (row - 1) * width + col
            col < width && add_edge!(graph, v, v + 1)
            row < height && add_edge!(graph, v, v + width)
        end
        counties = repeat(vcat(fill("west", 3), fill("core", 2), fill("east", 3)), height)
        rules = Dict("west" => RegionConstraint(min_internal=2, max_crossing=2),
                     "core" => RegionConstraint(max_touching=3),
                     "east" => RegionConstraint(min_internal=2, max_crossing=2))
        return graph, counties, rules, 8, 5, 7
    end
    throw(ArgumentError("unknown fixture: $fixture"))
end

function synthetic_problem(fixture, omega)
    graph, counties, rules, k, lo, hi = synthetic_graph(fixture)
    return PartitionProblem(graph, ones(Int, nv(graph)), k; min_pop=lo, max_pop=hi,
        region_ids=counties, region_constraints=rules,
        conductance=county_conductance(counties, omega))
end

function synthetic_main(args=ARGS)
    allowed = ("--out", "--seeds", "--first-seed", "--fixture", "--max-seconds",
               "--max-backtracks", "--max-backtracks-per-attempt", "--max-cut-evaluations",
               "--max-tree-draws", "--max-tree-steps",
               "--max-restarts", "--trees-per-block", "--cuts-per-tree", "--temperature", "--mode",
               "--target-regional-violation")
    if args == ["--help"]
        println("synthetic.jl --out FILE [--seeds N] [--first-seed N] [--fixture grid|crossings] [--target-regional-violation N]")
        return
    end
    options = cli_args(args, allowed)
    path = required_arg(options, "--out")
    ispath(path) && throw(ArgumentError("output path already exists: $path"))
    seeds = parse(Int, get(options, "--seeds", "3"))
    seeds > 0 || throw(ArgumentError("--seeds must be positive"))
    first_seed = parse(UInt64, get(options, "--first-seed", "1"))
    fixture = get(options, "--fixture", "grid")
    runs = Dict{String,Any}[]
    for setting in benchmark_matrix()
        problem = synthetic_problem(fixture, setting.omega)
        config = method_config(setting.method; alpha=setting.alpha, config_options(options)...)
        # Compile the same specialization before comparing small search runtimes.
        warmup = method_config(setting.method; region_mode=config.region_mode,
                               max_tree_draws=32, max_seconds=Inf, max_restarts=0)
        polyacut(Xoshiro(0), problem, warmup)
        for offset in 0:(seeds - 1)
            seed = Base.checked_add(first_seed, UInt64(offset))
            result = polyacut(Xoshiro(seed), problem, config)
            metrics = run_metrics(result)
            merge!(metrics, Dict("fixture" => fixture, "method" => string(setting.method),
                                 "omega" => setting.omega, "seed" => string(seed),
                                 "configuration" => fields_dict(config),
                                 "julia_version" => string(VERSION)))
            push!(runs, metrics)
        end
    end
    mkpath(dirname(path))
    write_json(path, runs)
    println("Wrote ", length(runs), " runs to ", path)
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    synthetic_main()
end
