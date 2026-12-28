"""
    PartitionProblem(graph, populations, districts; min_pop, max_pop,
                     region_ids=nothing, region_constraints=Dict(), conductance=(u,v)->1)

Snapshot a connected, simple, undirected Graphs.jl graph on vertices `1:n`.
The conductance callback is called once for each undirected edge with `u < v`.
Regional labels are categorical keys, indexed in first-occurrence order.
"""
struct PartitionProblem{R}
    adjacency::Vector{Vector{Int}}
    conductance::Vector{Vector{Float64}}
    populations::Vector{Int}
    districts::Int
    min_pop::Int
    max_pop::Int
    total_population::Int
    regions::Vector{Int}
    labels::Vector{R}
    rules::Vector{RegionConstraint}
end

function PartitionProblem(graph::AbstractGraph, populations::AbstractVector{<:Integer},
                          districts::Integer; min_pop::Integer, max_pop::Integer,
                          region_ids=nothing, region_constraints=Dict(),
                          conductance=(u, v) -> 1.0)
    n = nv(graph)
    !is_directed(graph) || throw(ArgumentError("graph must be undirected"))
    n > 0 && is_connected(graph) || throw(ArgumentError("graph must be nonempty and connected"))
    length(populations) == n || throw(ArgumentError("provide one population per vertex"))
    all(>=(0), populations) || throw(ArgumentError("populations must be nonnegative"))
    districts > 0 || throw(ArgumentError("district count must be positive"))
    0 <= min_pop <= max_pop || throw(ArgumentError("require 0 <= min_pop <= max_pop"))
    pop = collect(Int, populations)
    total = sum(Int128, pop)
    total <= typemax(Int) || throw(ArgumentError("total population exceeds the supported Int range"))

    adjacency = [Int[] for _ in 1:n]
    weights = [Float64[] for _ in 1:n]
    edge_list = sort!([minmax(Int(src(edge)), Int(dst(edge))) for edge in edges(graph)])
    previous = (0, 0)
    for (u, v) in edge_list
        u != v || throw(ArgumentError("self-loops are unsupported"))
        (u, v) != previous || throw(ArgumentError("parallel edges are unsupported"))
        w = Float64(conductance(u, v))
        isfinite(w) && w > 0 || throw(ArgumentError("conductance on ($u, $v) must be positive and finite"))
        push!(adjacency[u], v)
        push!(adjacency[v], u)
        push!(weights[u], w)
        push!(weights[v], w)
        previous = (u, v)
    end

    if isnothing(region_ids)
        isempty(region_constraints) || throw(ArgumentError("regional constraints require region_ids"))
        labels = Union{}[]
        regions = Int[]
        rules = RegionConstraint[]
    else
        length(region_ids) == n || throw(ArgumentError("provide one region label per vertex"))
        labels = unique(collect(region_ids))
        index = Dict(label => i for (i, label) in enumerate(labels))
        regions = [index[label] for label in region_ids]
        all(haskey(index, label) for label in keys(region_constraints)) ||
            throw(ArgumentError("regional constraints reference an unknown label"))
        rules = [get(region_constraints, label, RegionConstraint()) for label in labels]
        all(rule -> rule isa RegionConstraint, rules) ||
            throw(ArgumentError("regional constraint values must be RegionConstraint instances"))
    end
    return PartitionProblem(adjacency, weights, pop, Int(districts), Int(min_pop), Int(max_pop),
                            Int(total), regions, labels, RegionConstraint[rules...])
end

"""Local graph passed to `spanning_tree`. Its adjacency and conductance rows share an index."""
struct InducedBlock
    vertices::Vector{Int}
    adjacency::Vector{Vector{Int}}
    conductance::Vector{Vector{Float64}}
    regions::Vector{Int}
end

function induced_block(problem::PartitionProblem, vertices::Vector{Int}, check)
    index = Dict(v => i for (i, v) in enumerate(vertices))
    adjacency = [Int[] for _ in vertices]
    weights = [Float64[] for _ in vertices]
    for (i, u) in enumerate(vertices)
        check()
        for (v, w) in zip(problem.adjacency[u], problem.conductance[u])
            j = get(index, v, 0)
            if j > 0
                push!(adjacency[i], j)
                push!(weights[i], w)
            end
        end
    end
    regions = isempty(problem.regions) ? Int[] : problem.regions[vertices]
    return InducedBlock(vertices, adjacency, weights, regions)
end
