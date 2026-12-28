tree_strategy(strategy::TreeStrategy) = strategy
function tree_strategy(strategy::Symbol)
    strategy === :uniform && return UniformTree()
    strategy === :weighted && return WeightedTree()
    strategy === :hierarchical && return HierarchicalTree()
    throw(ArgumentError("unknown tree strategy: $strategy"))
end

"""
    spanning_tree(rng, strategy, block::InducedBlock, check)

Return one local parent index per vertex, with exactly one zero for the root.
Custom strategies subtype `TreeStrategy` and extend this method. Call `check()`
periodically during tree generation to honor the search deadline.
"""
function spanning_tree(rng::AbstractRNG, ::UniformTree, block::InducedBlock, check)
    return wilson(rng, block.adjacency, nothing, check)
end

function spanning_tree(rng::AbstractRNG, ::WeightedTree, block::InducedBlock, check)
    cumulative = map(block.conductance) do row
        check()
        isempty(row) ? Float64[] : cumsum(row ./ maximum(row))
    end
    return wilson(rng, block.adjacency, cumulative, check)
end

function walk_neighbor(rng, row, ::Nothing)
    return rand(rng, row)
end

function walk_neighbor(rng, row, cumulative::Vector{Float64})
    draw = rand(rng) * last(cumulative)
    # searchsortedlast skips zero-mass entries and handles a draw of exactly zero.
    j = min(length(row), searchsortedlast(cumulative, draw) + 1)
    return row[j]
end

function wilson(rng, adjacency, cumulative, check)
    n = length(adjacency)
    in_tree = falses(n)
    in_tree[1] = true
    parent = zeros(Int, n)
    for start in 2:n
        check()
        v = start
        while !in_tree[v]
            check()
            row = isnothing(cumulative) ? nothing : cumulative[v]
            # Overwriting the successor erases loops in chronological order.
            parent[v] = walk_neighbor(rng, adjacency[v], row)
            v = parent[v]
        end
        v = start
        while !in_tree[v]
            check()
            in_tree[v] = true
            v = parent[v]
        end
    end
    return parent
end

function regional_components(block::InducedBlock, check)
    component_of = zeros(Int, length(block.vertices))
    components = Vector{Int}[]
    for start in eachindex(component_of)
        check()
        component_of[start] == 0 || continue
        members = [start]
        push!(components, members)
        id = length(components)
        component_of[start] = id
        cursor = 1
        while cursor <= length(members)
            check()
            v = members[cursor]
            for u in block.adjacency[v]
                if component_of[u] == 0 && block.regions[u] == block.regions[v]
                    component_of[u] = id
                    push!(members, u)
                end
            end
            cursor += 1
        end
    end
    return component_of, components
end

function add_tree_edge!(tree, u, v)
    push!(tree[u], v)
    push!(tree[v], u)
end

function spanning_tree(rng::AbstractRNG, ::HierarchicalTree, block::InducedBlock, check)
    isempty(block.regions) && return spanning_tree(rng, UniformTree(), block, check)
    component_of, components = regional_components(block, check)
    length(components) == 1 && return spanning_tree(rng, UniformTree(), block, check)
    tree = [Int[] for _ in block.vertices]
    local_index = zeros(Int, length(block.vertices))
    for members in components
        for (i, v) in enumerate(members)
            local_index[v] = i
        end
        internal = map(members) do v
            check()
            [local_index[u] for u in block.adjacency[v] if component_of[u] == component_of[v]]
        end
        parent = wilson(rng, internal, nothing, check)
        for i in 2:length(members)
            add_tree_edge!(tree, members[i], members[parent[i]])
        end
    end

    bridges = Dict{Tuple{Int,Int},Vector{Tuple{Int,Int}}}()
    for (v, row) in enumerate(block.adjacency)
        check()
        a = component_of[v]
        for u in row
            b = component_of[u]
            if a < b
                push!(get!(() -> Tuple{Int,Int}[], bridges, (a, b)), (v, u))
            end
        end
    end
    quotient = [Int[] for _ in components]
    for (a, b) in sort!(collect(keys(bridges)))
        add_tree_edge!(quotient, a, b)
    end
    parent = wilson(rng, quotient, nothing, check)
    for a in 2:length(components)
        endpoints = rand(rng, bridges[minmax(a, parent[a])])
        add_tree_edge!(tree, endpoints...)
    end

    rooted = zeros(Int, length(tree))
    stack = [1]
    while !isempty(stack)
        check()
        v = pop!(stack)
        for u in tree[v]
            u == rooted[v] && continue
            rooted[u] = v
            push!(stack, u)
        end
    end
    return rooted
end
