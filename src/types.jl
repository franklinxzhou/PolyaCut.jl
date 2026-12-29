"""Regional limits. Use `nothing` for an unrestricted maximum."""
struct RegionConstraint
    min_internal::Int
    max_crossing::Union{Nothing,Int}
    max_touching::Union{Nothing,Int}

    function RegionConstraint(; min_internal::Integer=0,
                              max_crossing::Union{Nothing,Integer}=nothing,
                              max_touching::Union{Nothing,Integer}=nothing)
        min_internal >= 0 || throw(ArgumentError("min_internal must be nonnegative"))
        for limit in (max_crossing, max_touching)
            isnothing(limit) || limit >= 0 || throw(ArgumentError("regional maxima must be nonnegative"))
        end
        return new(min_internal, max_crossing, max_touching)
    end
end

struct RegionCounts
    internal::Int
    crossing::Int
    touching::Int
end

struct RegionViolation
    packing::Int
    crossing::Int
    touching::Int
end

struct ValidationReport{R}
    balanced::Bool
    region_feasible::Bool
    assignment_valid::Bool
    district_populations::Vector{Int}
    district_sizes::Vector{Int}
    population_ok::BitVector
    contiguous::BitVector
    region_counts::Dict{R,RegionCounts}
    region_violations::Dict{R,RegionViolation}
end

abstract type TreeStrategy end
struct UniformTree <: TreeStrategy end
struct WeightedTree <: TreeStrategy end
struct HierarchicalTree <: TreeStrategy end

"""Regional deficit totals, split-region count, and population-share imbalance for a cut."""
struct CutTerms
    packing::Int128
    crossing::Int128
    touching::Int128
    fragmentation::Int
    balance::Float64
end

"""Nonnegative weights for the five fields of `CutTerms`."""
Base.@kwdef struct ScoreWeights
    packing::Float64 = 1.0
    crossing::Float64 = 1.0
    touching::Float64 = 1.0
    fragmentation::Float64 = 0.0
    balance::Float64 = 0.0
end

"""Search limits and branching settings. A restart is an additional attempt after the first."""
struct PolyaCutConfig{T,S}
    alpha::Float64
    temperature::Float64
    tree_strategy::T
    region_mode::Symbol
    regional_lookahead::Bool
    scoring::S
    trees_per_block::Int
    cuts_per_tree::Int
    max_tree_draws::Int
    max_tree_steps::Int
    max_cut_evaluations::Int
    max_backtracks::Int
    max_backtracks_per_attempt::Union{Nothing,Int}
    max_seconds::Float64
    max_restarts::Int
    target_regional_violation::Union{Nothing,Int128}
end

function PolyaCutConfig(; alpha=1.0, temperature=1.0, tree_strategy=:uniform,
                       region_mode=:soft, regional_lookahead=true, scoring=ScoreWeights(),
                       trees_per_block=8, cuts_per_tree=8, max_tree_draws=10_000, max_tree_steps=5_000_000,
                       max_cut_evaluations=2_000_000, max_backtracks=1000, max_backtracks_per_attempt=nothing,
                       max_seconds=60.0, max_restarts=2, target_regional_violation=nothing)
    target = target_regional_violation
    isnothing(target) || (target isa Integer && !(target isa Bool) && 0 <= target <= typemax(Int128)) ||
        throw(ArgumentError("target_regional_violation must be a nonnegative integer fitting in Int128"))
    return PolyaCutConfig{typeof(tree_strategy),typeof(scoring)}(
        alpha, temperature, tree_strategy, region_mode, regional_lookahead, scoring,
        trees_per_block, cuts_per_tree, max_tree_draws, max_tree_steps, max_cut_evaluations, max_backtracks,
        max_backtracks_per_attempt, max_seconds, max_restarts, target,
    )
end

"""A recorded division. Leaf districts are numbered in left-to-right order."""
struct PartitionNode
    population::Int
    vertex_count::Int
    districts::Int
    district::Union{Nothing,Int}
    children::Union{Nothing,Tuple{PartitionNode,PartitionNode}}
end

struct CompletedCandidate
    elapsed_seconds::Float64
    packing::Int128
    crossing::Int128
    touching::Int128
end

struct DifficultBlock{R}
    reason::Symbol
    vertices::Int
    population::Int
    districts::Int
    depth::Int
    regions::Vector{R}
end

Base.@kwdef mutable struct SearchDiagnostics{R}
    runtime_seconds::Float64 = 0.0
    attempts::Int = 0
    successful_splits::Int = 0
    failed_splits::Int = 0
    tree_draws::Int = 0
    tree_step_limit_hits::Int = 0
    cut_evaluations::Int = 0
    backtracks::Int = 0
    attempt_backtrack_limit_hits::Int = 0
    regional_prunes::Int = 0
    max_depth::Int = 0
    difficult_blocks::Vector{DifficultBlock{R}} = DifficultBlock{R}[]
    completed_candidates::Vector{CompletedCandidate} = CompletedCandidate[]
    time_to_first_balanced::Union{Nothing,Float64} = nothing
    first_balanced_regional_violation::Union{Nothing,Int128} = nothing
    first_balanced_attempt::Union{Nothing,Int} = nothing
    time_to_first_feasible::Union{Nothing,Float64} = nothing
    time_to_target_regional_violation::Union{Nothing,Float64} = nothing
    target_attempt::Union{Nothing,Int} = nothing
end

"""Result with status `:feasible`, `:balanced`, or `:exhausted` and a separate termination reason."""
struct PartitionResult{R,C}
    status::Symbol
    termination::Symbol
    assignment::Union{Nothing,Vector{Int}}
    validation::Union{Nothing,ValidationReport{R}}
    hierarchy::Union{Nothing,PartitionNode}
    diagnostics::SearchDiagnostics{R}
    config::C
    rng_type::Type
    julia_version::VersionNumber
end
