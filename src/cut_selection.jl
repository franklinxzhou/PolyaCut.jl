"""Convert cut statistics to a finite score. Lower scores receive more sampling weight."""
function cut_score(weights::ScoreWeights, terms::CutTerms)
    return weights.packing * terms.packing + weights.crossing * terms.crossing +
           weights.touching * terms.touching + weights.fragmentation * terms.fragmentation +
           weights.balance * terms.balance
end
cut_score(scoring, terms::CutTerms) = scoring(terms)

struct CutCandidate
    vertex::Int
    score::Float64
    deficits::NTuple{3,Int128}
end

function candidate_cuts(state, block, stats, parent, frontier, check)
    config, problem = state.config, state.problem
    k = block.districts
    size = length(block.vertices)
    by_allocation = [CutCandidate[] for _ in 1:(k - 1)]
    state.diagnostics.cut_evaluations < config.max_cut_evaluations ||
        throw(SearchLimit(:max_cut_evaluations))
    for v in eachindex(parent)
        check()
        parent[v] == 0 && continue
        pop_a, size_a = stats.populations[v], stats.sizes[v]
        allocations = allocation_interval(pop_a, block.population - pop_a, size_a, size - size_a,
                                          k, problem.min_pop, problem.max_pop)
        isempty(allocations) && continue
        child = subtree_regions(stats, v)
        fragmentation = count(entry -> last(entry).vertices < block.regions[first(entry)].vertices, child)
        for a in allocations
            state.diagnostics.cut_evaluations >= config.max_cut_evaluations && return by_allocation
            check()
            state.diagnostics.cut_evaluations += 1
            deficits = split_deficits(problem, frontier, block.regions, child, size, size_a, k, a, check)
            if config.region_mode === :strict && !all(iszero, deficits)
                state.diagnostics.regional_prunes += 1
                continue
            end
            scored_deficits = config.regional_lookahead ? deficits : (Int128(0), Int128(0), Int128(0))
            balance = block.population == 0 ? 0.0 : abs(pop_a / block.population - a / k)
            score = Float64(cut_score(config.scoring, CutTerms(scored_deficits..., fragmentation, balance)))
            isfinite(score) || throw(ArgumentError("cut score must be finite"))
            push!(by_allocation[a], CutCandidate(v, score, deficits))
        end
    end
    return by_allocation
end

function sample_logweights(rng, logweight, support, check)
    peak = maximum(logweight, support)
    total = 0.0
    for index in support
        check()
        total += exp(logweight(index) - peak)
    end
    target = rand(rng) * total
    chosen = first(support)
    for index in support
        check()
        weight = exp(logweight(index) - peak)
        if weight > 0
            chosen = index
            target -= weight
            target < 0 && break
        end
    end
    return chosen
end

function sample_cut!(rng, by_allocation, logweights, temperature, check)
    support = findall(!isempty, by_allocation)
    isempty(support) && return nothing
    a = sample_logweights(rng, i -> logweights[i], support, check)
    edges = by_allocation[a]
    minimum_score = minimum(edge -> edge.score, edges)
    i = sample_logweights(rng, j -> -(edges[j].score - minimum_score) / temperature,
                          eachindex(edges), check)
    candidate = edges[i]
    edges[i] = last(edges)
    pop!(edges)
    return a, candidate
end
