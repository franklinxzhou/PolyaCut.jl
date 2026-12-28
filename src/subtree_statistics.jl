struct RegionPiece
    population::Int
    vertices::Int
end

Base.:+(a::RegionPiece, b::RegionPiece) =
    RegionPiece(a.population + b.population, a.vertices + b.vertices)
Base.:-(a::RegionPiece, b::RegionPiece) =
    RegionPiece(a.population - b.population, a.vertices - b.vertices)
const EMPTY_PIECE = RegionPiece(0, 0)
const RegionSummary = Dict{Int,RegionPiece}

function summarize_regions(problem, vertices, active, check)
    summary = RegionSummary()
    if active && !isempty(problem.regions)
        for v in vertices
            check()
            r = problem.regions[v]
            summary[r] = get(summary, r, EMPTY_PIECE) + RegionPiece(problem.populations[v], 1)
        end
    end
    return summary
end

struct SubtreeStatistics
    order::Vector{Int}
    first::Vector{Int}
    sizes::Vector{Int}
    populations::Vector{Int}
    regions::Vector{RegionSummary}
end

function subtree_statistics(problem, block, parent, summarize, check)
    n = length(block.vertices)
    length(parent) == n || throw(ArgumentError("tree strategy returned the wrong number of parents"))
    children = [Int[] for _ in 1:n]
    root = 0
    for (v, u) in enumerate(parent)
        check()
        if u == 0
            root == 0 || throw(ArgumentError("tree strategy returned multiple roots"))
            root = v
        else
            u in block.adjacency[v] || throw(ArgumentError("tree strategy returned a non-edge"))
            push!(children[u], v)
        end
    end
    root > 0 || throw(ArgumentError("tree strategy returned no root"))
    order = Int[]
    sizehint!(order, n)
    first = zeros(Int, n)
    stack = [root]
    while !isempty(stack)
        check()
        v = pop!(stack)
        push!(order, v)
        first[v] = length(order)
        append!(stack, Iterators.reverse(children[v]))
    end
    length(order) == n || throw(ArgumentError("tree strategy returned a disconnected tree"))

    sizes = ones(Int, n)
    pops = problem.populations[block.vertices]
    regions = RegionSummary[]
    if summarize && !isempty(block.regions)
        regions = [RegionSummary(block.regions[v] => RegionPiece(pops[v], 1)) for v in 1:n]
    end
    for v in Iterators.reverse(order)
        check()
        u = parent[v]
        u == 0 && break
        sizes[u] += sizes[v]
        pops[u] += pops[v]
        isempty(regions) && continue
        for (r, piece) in regions[v]
            regions[u][r] = get(regions[u], r, EMPTY_PIECE) + piece
        end
    end
    return SubtreeStatistics(order, first, sizes, pops, regions)
end

subtree_regions(stats, v) = isempty(stats.regions) ? RegionSummary() : stats.regions[v]

function cut_vertices(block, stats, v)
    linear = block.vertices[stats.order]
    lo = stats.first[v]
    hi = lo + stats.sizes[v] - 1
    return linear[lo:hi], vcat(linear[1:(lo - 1)], linear[(hi + 1):end])
end

function subtract_regions(parent, child)
    complement = RegionSummary()
    for (r, piece) in parent
        remainder = piece - get(child, r, EMPTY_PIECE)
        remainder.vertices > 0 && (complement[r] = remainder)
    end
    return complement
end
