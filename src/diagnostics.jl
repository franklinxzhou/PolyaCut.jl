struct SearchLimit <: Exception
    reason::Symbol
end

struct TreeStepLimit <: Exception end

elapsed(start::UInt64) = (time_ns() - start) / 1e9

mutable struct SearchState{R,P,C,G,T}
    problem::P
    config::C
    rng::G
    strategy::T
    use_regions::Bool
    start::UInt64
    diagnostics::SearchDiagnostics{R}
    attempt_start_backtracks::Int
    assignment::Union{Nothing,Vector{Int}}
    validation::Union{Nothing,ValidationReport{R}}
    hierarchy::Union{Nothing,PartitionNode}
    best_violations::Int128
end

function SearchState(problem::PartitionProblem{R}, config, rng, strategy, start) where {R}
    score_uses_regions = !(config.scoring isa ScoreWeights) || config.scoring.fragmentation > 0
    use_regions = !isempty(problem.regions) &&
                  (config.regional_lookahead || config.region_mode === :strict || score_uses_regions)
    return SearchState(problem, config, rng, strategy, use_regions, start, SearchDiagnostics{R}(), 0,
                       nothing, nothing, nothing, typemax(Int128))
end

function check_deadline(state)
    elapsed(state.start) >= state.config.max_seconds && throw(SearchLimit(:max_seconds))
    return nothing
end

function note_problem!(state, block, reason)
    diagnostics = state.diagnostics
    # Bound storage while retaining representative blocks for inspection.
    length(diagnostics.difficult_blocks) >= 32 && return nothing
    problem = state.problem
    regions = if isempty(problem.regions)
        problem.labels
    else
        indices = if state.use_regions
            sort!(collect(keys(block.regions)))
        else
            sort!(unique(problem.regions[block.vertices]))
        end
        problem.labels[indices]
    end
    record = DifficultBlock(reason, length(block.vertices), block.population, block.districts,
                            block.depth, regions)
    push!(diagnostics.difficult_blocks, record)
    return nothing
end
