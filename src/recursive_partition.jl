mutable struct SearchBlock
    vertices::Vector{Int}
    population::Int
    districts::Int
    depth::Int
    regions::RegionSummary
    children::Union{Nothing,Tuple{SearchBlock,SearchBlock}}
end

function validate_config(config)
    isfinite(config.alpha) && config.alpha > 0 || throw(ArgumentError("alpha must be positive and finite"))
    isfinite(config.temperature) && config.temperature > 0 ||
        throw(ArgumentError("temperature must be positive and finite"))
    config.region_mode in (:soft, :strict) || throw(ArgumentError("region_mode must be :soft or :strict"))
    config.max_seconds >= 0 || throw(ArgumentError("max_seconds must be nonnegative"))
    for field in (:trees_per_block, :cuts_per_tree, :max_tree_draws, :max_tree_steps, :max_cut_evaluations,
                  :max_backtracks, :max_restarts)
        getproperty(config, field) >= 0 || throw(ArgumentError("$field must be nonnegative"))
    end
    attempt_limit = config.max_backtracks_per_attempt
    isnothing(attempt_limit) || attempt_limit >= 0 ||
        throw(ArgumentError("max_backtracks_per_attempt must be nonnegative"))
    if config.scoring isa ScoreWeights
        for field in fieldnames(ScoreWeights)
            w = getproperty(config.scoring, field)
            isfinite(w) && w >= 0 || throw(ArgumentError("score weights must be nonnegative and finite"))
        end
    end
    return nothing
end

function feasible_root(problem)
    k = problem.districts
    return k <= length(problem.populations) && maximum(problem.populations) <= problem.max_pop &&
           Int128(k) * problem.min_pop <= problem.total_population <= Int128(k) * problem.max_pop
end

function snapshot(block, assignment, last_label)
    size = length(block.vertices)
    if isnothing(block.children)
        block.districts == 1 || error("internal search error: incomplete leaf")
        label = (last_label[] += 1)
        assignment[block.vertices] .= label
        return PartitionNode(block.population, size, 1, label, nothing)
    end
    left, right = block.children
    children = (snapshot(left, assignment, last_label), snapshot(right, assignment, last_label))
    return PartitionNode(block.population, size, block.districts, nothing, children)
end

function record_candidate!(state, root)
    assignment = zeros(Int, length(root.vertices))
    hierarchy = snapshot(root, assignment, Ref(0))
    report = validate_partition(state.problem, assignment)
    report.balanced || error("internal search error: candidate failed independent validation")
    diagnostics = state.diagnostics
    seconds = elapsed(state.start)
    packing, crossing, touching = violation_totals(values(report.region_violations))
    if state.config.region_mode === :strict && !report.region_feasible
        error("internal search error: strict frontier disagrees with independent validation")
    end
    push!(diagnostics.completed_candidates, CompletedCandidate(seconds, packing, crossing, touching))
    total = packing + crossing + touching
    if isnothing(diagnostics.time_to_first_balanced)
        diagnostics.time_to_first_balanced = seconds
        diagnostics.first_balanced_regional_violation = total
        diagnostics.first_balanced_attempt = diagnostics.attempts
    end
    if total < state.best_violations
        state.assignment = assignment
        state.validation = report
        state.hierarchy = hierarchy
        state.best_violations = total
    end
    target = state.config.target_regional_violation
    attained = !isnothing(target) && total <= target
    if attained
        diagnostics.time_to_target_regional_violation = seconds
        diagnostics.target_attempt = diagnostics.attempts
    end
    if report.region_feasible
        diagnostics.time_to_first_feasible = seconds
        return :feasible
    end
    return attained ? :target_regional_violation : nothing
end

function try_cut!(state, pending, root, block, stats, a, candidate, frontier, check)
    problem = state.problem
    v = candidate.vertex
    k = block.districts
    size_a = stats.sizes[v]
    size = length(block.vertices)
    pop_a = stats.populations[v]
    vertices_a, vertices_c = cut_vertices(block, stats, v)
    regions_a = subtree_regions(stats, v)
    regions_c = subtract_regions(block.regions, regions_a)
    left = SearchBlock(vertices_a, pop_a, a, block.depth + 1, regions_a, nothing)
    right = SearchBlock(vertices_c, block.population - pop_a, k - a, block.depth + 1, regions_c, nothing)
    block.children = (left, right)
    state.diagnostics.max_depth = max(state.diagnostics.max_depth, left.depth)
    state.diagnostics.successful_splits += 1
    replace_frontier!(problem, frontier, block.regions, regions_a, size, size_a, k, a, 1)

    # Finished leaves remain represented in the frontier bounds. The stack holds
    # only unfinished blocks, with the left child searched before the right.
    right.districts > 1 && push!(pending, right)
    left.districts > 1 && push!(pending, left)
    try
        return search!(state, pending, root, Frontier(frontier.bounds, candidate.deficits), check)
    finally
        left.districts > 1 && pop!(pending)
        right.districts > 1 && pop!(pending)
        replace_frontier!(problem, frontier, block.regions, regions_a, size, size_a, k, a, -1)
        block.children = nothing
    end
end

function draw_tree(state, induced, check)
    remaining = state.config.max_tree_steps
    function tree_check()
        check()
        remaining > 0 || throw(TreeStepLimit())
        remaining -= 1
        return nothing
    end
    return spanning_tree(state.rng, state.strategy, induced, tree_check)
end

function search!(state, pending, root, frontier, check)
    isempty(pending) && return record_candidate!(state, root)
    check()
    block = pop!(pending)
    try
        config = state.config
        diagnostics = state.diagnostics
        induced = induced_block(state.problem, block.vertices, check)
        logweights = allocation_logweights(block.districts, config.alpha)
        for _ in 1:config.trees_per_block
            check()
            diagnostics.tree_draws < config.max_tree_draws || throw(SearchLimit(:max_tree_draws))
            diagnostics.tree_draws += 1
            parent = try
                draw_tree(state, induced, check)
            catch error
                error isa TreeStepLimit || rethrow()
                diagnostics.tree_step_limit_hits += 1
                diagnostics.failed_splits += 1
                continue
            end
            stats = subtree_statistics(state.problem, induced, parent, state.use_regions, check)
            candidates = candidate_cuts(state, block, stats, parent, frontier, check)
            if all(isempty, candidates)
                diagnostics.failed_splits += 1
                continue
            end
            for _ in 1:config.cuts_per_tree
                check()
                chosen = sample_cut!(state.rng, candidates, logweights, config.temperature, check)
                isnothing(chosen) && break
                a, cut = chosen
                termination = try_cut!(state, pending, root, block, stats, a, cut, frontier, check)
                isnothing(termination) || return termination
                diagnostics.failed_splits += 1
                check()
                diagnostics.backtracks < config.max_backtracks || throw(SearchLimit(:max_backtracks))
                limit = config.max_backtracks_per_attempt
                if !isnothing(limit) && diagnostics.backtracks - state.attempt_start_backtracks >= limit
                    throw(SearchLimit(:max_backtracks_per_attempt))
                end
                diagnostics.backtracks += 1
            end
        end
        note_problem!(state, block, :block_search_exhausted)
        return nothing
    catch error
        if error isa SearchLimit
            note_problem!(state, block, error.reason)
        end
        rethrow()
    finally
        push!(pending, block)
    end
end

function run_search!(state, check)
    problem, config = state.problem, state.config
    feasible_root(problem) || return :infeasible_population
    vertices = collect(eachindex(problem.populations))
    summary = summarize_regions(problem, vertices, state.use_regions, check)
    frontier = root_frontier(problem, summary, length(vertices), problem.districts)
    root = SearchBlock(vertices, problem.total_population, problem.districts, 0, summary, nothing)
    if config.region_mode === :strict && !all(iszero, frontier.deficits)
        state.diagnostics.regional_prunes += 1
        note_problem!(state, root, :infeasible_regional_bound)
        return :infeasible_regional_bound
    end
    for _ in 0:config.max_restarts
        check()
        state.diagnostics.attempts += 1
        state.attempt_start_backtracks = state.diagnostics.backtracks
        pending = root.districts == 1 ? SearchBlock[] : [root]
        termination = try
            search!(state, pending, root, frontier, check)
        catch error
            error isa SearchLimit && error.reason === :max_backtracks_per_attempt || rethrow()
            state.diagnostics.attempt_backtrack_limit_hits += 1
            nothing
        end
        isnothing(termination) || return termination
        root.districts == 1 && return :completed_single_district
    end
    return :exhausted_restarts
end

"""
    polyacut(rng::AbstractRNG, problem, config=PolyaCutConfig())

Construct a complete, contiguous, population-balanced partition with bounded
randomized search. A soft regional search keeps the lowest-violation complete
candidate. Set `target_regional_violation` to stop when a complete candidate
passes the population and connectivity audit and meets the target. Pass
`max_seconds=Inf` and finite work limits for deterministic replay.
"""
function polyacut(rng::AbstractRNG, problem::PartitionProblem, config::PolyaCutConfig=PolyaCutConfig())
    start = time_ns()
    validate_config(config)
    state = SearchState(problem, config, rng, tree_strategy(config.tree_strategy), start)
    check() = check_deadline(state)
    reason = try
        run_search!(state, check)
    catch error
        error isa SearchLimit || rethrow()
        error.reason
    end
    state.diagnostics.runtime_seconds = elapsed(start)
    status = if isnothing(state.assignment)
        :exhausted
    elseif state.validation.region_feasible
        :feasible
    else
        :balanced
    end
    return PartitionResult(status, reason, state.assignment, state.validation, state.hierarchy,
                           state.diagnostics, config, typeof(rng), VERSION)
end
