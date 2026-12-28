using Test

include("ohio_house.jl")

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
        @test_throws ArgumentError write_ohio_result(folder, fixture, result, settings, seed, 1.5)
        exhausted = polyacut(Xoshiro(seed), p, method_config(settings.method; max_tree_draws=0))
        folder = joinpath(root, "exhausted")
        write_ohio_result(folder, fixture, exhausted, settings, seed, 1.5)
        @test readdir(folder) == ["result.json"]
        @test JSON.parsefile(joinpath(folder, "result.json"))["validation"] === nothing
    end
end
