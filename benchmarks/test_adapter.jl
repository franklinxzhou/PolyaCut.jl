using Test

include("summarize_factorial.jl")

module TestedOhioBUDAdapter
import ..JSON
# The adapter uses the JSON module exposed by CycleWalk to read seed files.
const CycleWalk = (; JSON)
include("anneal_ohio_seed.jl")
end

@testset "Ohio v1 JSON and output interoperability" begin
    raw = JSON.parse("""
        {"directed":false,"multigraph":false,"graph":[],
         "nodes":[
            {"id":0,"POP20":2,"COUNTY":"West","NAME":"A","ENACTED_LOWER":99},
            {"id":1,"POP20":0,"COUNTY":"East","NAME":"B","ENACTED_LOWER":99},
            {"id":2,"POP20":2,"COUNTY":"East","NAME":"C","ENACTED_LOWER":99}
         ],
         "adjacency":[[{"id":1,"length":100}],
                      [{"id":0,"length":100},{"id":2,"length":10}],
                      [{"id":1,"length":10}]]}
        """)
    input = parse_ohio_graph(raw)
    @test input.ids == [0, 1, 2]
    @test input.populations == [2, 0, 2]
    @test input.counties == ["West", "East", "East"]
    @test ne(input.graph) == 2
    malformed = deepcopy(raw)
    reverse!(malformed["nodes"])
    @test_throws ArgumentError parse_ohio_graph(malformed)
    malformed = deepcopy(raw)
    empty!(malformed["adjacency"][1])
    @test_throws ArgumentError parse_ohio_graph(malformed)
    malformed = deepcopy(raw)
    push!(malformed["adjacency"][1], malformed["adjacency"][1][1])
    @test_throws ArgumentError parse_ohio_graph(malformed)

    @test (OHIO_MIN, OHIO_MAX) == (113228, 125145)
    rules, large, small = ohio_county_rules(["West", "East", "West"], [125146, 113227, 120000])
    @test (large, small) == (1, 1)
    @test rules["West"] == RegionConstraint(min_internal=2, max_crossing=1)
    @test rules["East"] == RegionConstraint(max_touching=2)
    @test_throws ArgumentError ohio_county_rules(["Mid"], [119186])

    @test length(benchmark_matrix()) == 24
    @test config_options(Dict("--max-backtracks-per-attempt" => "400")).max_backtracks_per_attempt == 400
    options = Dict("--task" => "25", "--seed" => "4")
    settings, seed = benchmark_settings(options)
    @test settings == first(benchmark_matrix())
    @test seed == 5
    p = PartitionProblem(input.graph, input.populations, 2; min_pop=2, max_pop=2,
        region_ids=input.counties, region_constraints=Dict("East" => RegionConstraint(max_touching=0)))
    fingerprint = bytes2hex(sha256(JSON.json(raw)))
    fixture = (; problem=p, input.ids, sha256=fingerprint)
    result = polyacut(Xoshiro(seed), p, method_config(settings.method; max_seconds=Inf,
                                                     max_backtracks=0))
    @test result.status == :balanced
    mktempdir() do root
        folder = joinpath(root, "run")
        write_ohio_result(folder, fixture, result, settings, seed, 1.5)
        @test readlines(joinpath(folder, "assignment.tsv")) ==
              ["quotient_id\tdistrict"; [string(id, '\t', d) for (id, d) in zip(input.ids, result.assignment)]]
        @test JSON.parsefile(joinpath(folder, "assignment.json")) ==
              Dict(string(id) => d for (id, d) in zip(input.ids, result.assignment))
        metadata = JSON.parsefile(joinpath(folder, "result.json"))
        @test metadata["graph_sha256"] == fingerprint
        @test metadata["seed"] == "5"
        @test metadata["configuration"]["max_seconds"] == "Inf"
        @test metadata["provenance"]["initializer"] == "PolyaCut"
        @test metadata["provenance"]["used_enacted_assignment"] == false
        @test metadata["status"] == "balanced"
        @test metadata["validation"]["balanced"] && !metadata["validation"]["region_feasible"]
        @test metadata["target_regional_violation"] === nothing
        @test metadata["target_regional_violation_attained"] === false
        @test metadata["time_to_target_regional_violation"] === nothing
        @test_throws ArgumentError write_ohio_result(folder, fixture, result, settings, seed, 1.5)

        options = config_options(Dict("--target-regional-violation" => "20", "--max-seconds" => "Inf"))
        @test options.target_regional_violation == 20
        @test_throws ArgumentError config_options(Dict("--target-regional-violation" => "1.5"))
        negative = config_options(Dict("--target-regional-violation" => "-1"))
        @test_throws ArgumentError method_config(settings.method; negative...)
        start = time_ns()
        handoff = polyacut(Xoshiro(seed), p, method_config(settings.method; options...))
        folder = joinpath(root, "handoff")
        write_ohio_result(folder, fixture, handoff, settings, seed, (time_ns() - start) / 1e9; start_ns=start)
        ids = string.(input.ids)
        loaded = TestedOhioBUDAdapter.load_polya_seed(folder, fingerprint, ids, 2, (2, 2))
        @test loaded.labels == handoff.assignment
        @test_throws ArgumentError TestedOhioBUDAdapter.load_polya_seed(folder, "wrong-graph", ids, 2, (2, 2))
        @test_throws ArgumentError TestedOhioBUDAdapter.load_polya_seed(folder, fingerprint, ["0", "1", "3"], 2, (2, 2))
        metadata = loaded.metadata
        @test metadata["termination"] == "target_regional_violation"
        @test metadata["status"] == "balanced" && !metadata["region_feasible"]
        @test metadata["target_regional_violation"] == metadata["configuration"]["target_regional_violation"] == 20
        @test metadata["target_regional_violation_attained"] === true
        @test metadata["target_attempt"] == metadata["first_balanced_attempt"] == metadata["balanced_candidates"] == 1
        @test metadata["time_to_target_regional_violation"] == metadata["time_to_first_balanced"]
        @test metadata["first_balanced_regional_violation"] == metadata["best_regional_violation"] > 0
        @test metadata["time_to_export_balanced"] >= metadata["construction_seconds_including_graph_load"]
        @test metadata["certified_initialization_seconds"] === nothing

        exhausted = polyacut(Xoshiro(seed), p, method_config(settings.method; max_tree_draws=0))
        folder = joinpath(root, "exhausted")
        write_ohio_result(folder, fixture, exhausted, settings, seed, 1.5)
        @test readdir(folder) == ["result.json"]
        @test JSON.parsefile(joinpath(folder, "result.json"))["validation"] === nothing
    end
end

@testset "Paired Ohio factorial and summary" begin
    @test FACTORIAL_TASKS == 32
    for (i, seed) in enumerate(21:28), (j, cell) in enumerate((:A, :B, :C, :D))
        spec = factorial_task(4 * (i - 1) + j)
        @test (spec.cell, spec.seed) == (cell, seed)
        @test spec.options.max_backtracks_per_attempt == 400
        @test spec.options.target_regional_violation === (cell in (:B, :D) ? 20 : nothing)
        budgets = (spec.options.max_seconds, spec.options.max_tree_draws,
                   spec.options.max_backtracks, spec.options.max_restarts + 1)
        @test budgets == (cell in (:A, :B) ? (120, 70_000, 8_000, 20) : (240, 210_000, 24_000, 60))
    end
    @test_throws ArgumentError factorial_task(33)
    @test pair_disagreement([1, 1, 2, 2], [2, 2, 1, 1]) == 0
    @test pair_disagreement([1, 1, 2, 2], [1, 2, 1, 2]) == 4 / 6

    mktempdir() do root
        spec = factorial_task(2)
        p = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1,
            region_ids=[:a, :b], region_constraints=Dict(:a => RegionConstraint(max_touching=0)))
        fixture = (; problem=p, ids=[0, 1], sha256="fixture")
        settings = FACTORIAL_SETTINGS
        config = method_config(settings.method; alpha=settings.alpha, spec.options...)
        start = time_ns()
        result = polyacut(Xoshiro(spec.seed), p, config)
        write_ohio_result(joinpath(root, "task-2"), fixture, result, settings, spec.seed,
                          (time_ns() - start) / 1e9; start_ns=start)
        out = joinpath(root, "summary")
        summarize_factorial(root, out)
        rows = readlines(joinpath(out, "runs.tsv"))
        @test length(rows) == 33
        @test startswith(rows[2], "1\tA\t21\tNA\tmissing_report\t")
        @test occursin("\tbalanced\ttarget_regional_violation\t", rows[3])
        cells = readlines(joinpath(out, "cells.tsv"))
        @test startswith(cells[3], "B\t8\t1\t7\t1\t1.0\t")
        @test_throws ArgumentError summarize_factorial(root, out)
    end
end
