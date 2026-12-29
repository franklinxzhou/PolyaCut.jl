using Test
using Random
using Graphs
using PolyaCut

const PC = PolyaCut
no_deadline() = nothing

@testset "Integer district allocations" begin
    for upper in 0:5, lower in 0:upper, a in 0:7, c in 0:7, k in 1:5, na in 0:4, nc in 0:4
        expected = [i for i in 1:(k - 1) if i <= na && k - i <= nc &&
                    i * lower <= a <= i * upper &&
                    (k - i) * lower <= c <= (k - i) * upper]
        @test collect(feasible_allocations(a, c, na, nc, k, lower, upper)) == expected
    end
    @test isempty(feasible_allocations(typemax(Int), 1, 2, 1, 3, 1, 2))
    @test collect(feasible_allocations(2, 8, 1, 4, 5, 2, 2)) == [1]
end

@testset "Spanning tree strategies" begin
    graph = cycle_graph(6)
    labels = ["a", "a", "b", "a", "b", "b"]
    p = PartitionProblem(graph, ones(Int, 6), 2; min_pop=2, max_pop=4, region_ids=labels,
                         conductance=(u, v) -> u == 1 ? 5.0 : 1.0)
    block = PC.induced_block(p, [5, 6, 1, 2, 3, 4], no_deadline)
    for strategy in (UniformTree(), WeightedTree(), HierarchicalTree()), seed in 1:20
        parent = spanning_tree(Xoshiro(seed), strategy, block, no_deadline)
        tree = SimpleGraph(6)
        @test count(iszero, parent) == 1
        for (v, u) in enumerate(parent)
            iszero(u) && continue
            @test has_edge(graph, block.vertices[u], block.vertices[v])
            add_edge!(tree, u, v)
        end
        @test is_connected(tree)
        @test ne(tree) == 5
        if strategy isa HierarchicalTree
            @test count(e -> block.regions[src(e)] != block.regions[dst(e)], edges(tree)) == 3
        end
        stats = PC.subtree_statistics(p, block, parent, true, no_deadline)
        @test stats.populations[findfirst(iszero, parent)] == 6
        @test stats.regions[findfirst(iszero, parent)][1].vertices == 3
    end

    # A triangle has tree masses 9, 9, and 1. The heavy edge has inclusion 18/19.
    triangle = complete_graph(3)
    p = PartitionProblem(triangle, [1, 1, 1], 2; min_pop=1, max_pop=2,
                         conductance=(u, v) -> (u, v) == (1, 2) ? 9 : 1)
    block = PC.induced_block(p, [1, 2, 3], no_deadline)
    for (strategy, probability) in ((WeightedTree(), 18 / 19), (UniformTree(), 2 / 3))
        rng = Xoshiro(123)
        parent_draw() = spanning_tree(rng, strategy, block, no_deadline)
        inclusion = count(_ -> parent_draw()[2] == 1, 1:6000) / 6000
        @test abs(inclusion - probability) < 0.025
    end
end

@testset "Beta-Binomial and conditional cut selection" begin
    for alpha in (0.01, 1.0, 2.0, 5.0, 1e300)
        logweights = PC.allocation_logweights(8, alpha)
        @test logweights ≈ reverse(logweights)
        if alpha == 1
            @test iszero(logweights)
        elseif alpha < 1
            @test logweights[1] > logweights[4]
        else
            @test logweights[1] < logweights[4]
        end
    end
    logweights = PC.allocation_logweights(4, 2.0)
    @test exp(logweights[2] - logweights[1]) ≈ 9 / 8
    rng = Xoshiro(32)
    buckets = [[PC.CutCandidate(1, 0.0, (0, 0, 0))],
               [PC.CutCandidate(v, 0.0, (0, 0, 0)) for v in 1:9],
               PC.CutCandidate[]]
    selected_first = count(1:4000) do _
        a, _ = PC.sample_cut!(rng, copy.(buckets), zeros(3), 1.0, no_deadline)
        a == 1
    end
    @test abs(selected_first / 4000 - 0.5) < 0.035
    cuts = [[PC.CutCandidate(2, 1e300, (0, 0, 0)), PC.CutCandidate(3, -1e300, (0, 0, 0))]]
    @test PC.sample_cut!(rng, cuts, [0.0], 1e-300, no_deadline)[2].vertex == 3
    @test PC.sample_cut!(rng, cuts, [0.0], 1e-300, no_deadline)[2].vertex == 2
    @test isnothing(PC.sample_cut!(rng, cuts, [0.0], 1.0, no_deadline))
    terms = CutTerms(1, 2, 3, 4, 0.25)
    @test cut_score(ScoreWeights(fragmentation=2, balance=4), terms) == 15
    @test cut_score(t -> t.fragmentation, terms) == 4
end

@testset "Independent validation and zero-population territory" begin
    p = PartitionProblem(path_graph(4), [2, 0, 1, 1], 2; min_pop=2, max_pop=2,
                         region_ids=[:a, :b, :c, :c],
                         region_constraints=Dict(:a => RegionConstraint(min_internal=1, max_crossing=0),
                                                 :b => RegionConstraint(max_touching=0)))
    report = validate_partition(p, [1, 1, 2, 2])
    @test report.balanced && !report.region_feasible
    @test report.district_populations == [2, 2]
    @test report.region_counts[:b] == RegionCounts(0, 1, 1)
    @test report.region_violations[:a] == RegionViolation(1, 1, 0)
    @test report.region_violations[:b] == RegionViolation(0, 0, 1)
    @test !validate_partition(p, [1, 2, 1, 2]).contiguous[1]
    @test !validate_partition(p, [1, 1, 1, 1]).balanced
    @test !validate_partition(p, [0, 1, 2, 2]).assignment_valid
    @test !validate_partition(p, [1, 2]).assignment_valid
    @test PC.block_bound(PC.RegionPiece(0, 1), 3, 2, 1, 4) == PC.RegionBound(0, 1, 1)
    @test PC.block_bound(PC.RegionPiece(0, 1), 3, 2, 0, 4) == PC.RegionBound(1, 0, 1)
end

function check_frontier_bounds(problem, blocks, report)
    aggregate = fill(PC.EMPTY_BOUND, length(problem.labels))
    for (vertices, k) in blocks
        summary = PC.summarize_regions(problem, vertices, true, no_deadline)
        frontier = PC.root_frontier(problem, summary, length(vertices), k)
        aggregate = aggregate .+ frontier.bounds
    end
    for (r, label) in enumerate(problem.labels)
        bound, exact = aggregate[r], report.region_counts[label]
        @test bound.internal >= exact.internal
        @test bound.crossing <= exact.crossing
        @test bound.touching <= exact.touching
    end
end

@testset "Exhaustive soundness on small graph frontiers" begin
    n = 5
    for graph in (path_graph(n), cycle_graph(n), star_graph(n)),
        (pop, lower, upper) in (([0, 0, 0, 0, 0], 0, 0), ([1, 0, 2, 1, 1], 0, 3),
                                ([1, 0, 2, 1, 1], 1, 3), ([1, 1, 1, 1, 1], 2, 3)),
        labels in ([:a, :b, :a, :b, :c], [:a, :a, :a, :b, :b]),
        k in 1:3
        problem = PartitionProblem(graph, pop, k; min_pop=lower, max_pop=upper, region_ids=labels)
        for choices in Iterators.product(ntuple(_ -> 1:k, n)...)
            assignment = collect(choices)
            report = validate_partition(problem, assignment)
            report.balanced || continue
            # Every coarsening of a known complete partition, with connected blocks
            # only, represents a possible frontier with a feasible descendant.
            for groups in Iterators.product(ntuple(_ -> 1:k, k)...)
                blocks = [(findall(d -> groups[d] == g, assignment), count(==(g), groups))
                          for g in unique(groups)]
                all(is_connected(first(induced_subgraph(graph, vertices))) for (vertices, _) in blocks) ||
                    continue
                check_frontier_bounds(problem, blocks, report)
            end
        end
    end
end

@testset "Frontier replacement and restoration" begin
    p = PartitionProblem(path_graph(6), [1, 1, 1, 1, 1, 1], 3; min_pop=2, max_pop=2,
                         region_ids=[:a, :a, :a, :b, :a, :a],
                         region_constraints=Dict(:a => RegionConstraint(min_internal=2, max_touching=2),
                                                 :b => RegionConstraint(max_crossing=0)))
    summary = PC.summarize_regions(p, collect(1:6), true, no_deadline)
    child = PC.summarize_regions(p, [1, 2], true, no_deadline)
    remainder = PC.summarize_regions(p, collect(3:6), true, no_deadline)
    frontier = PC.root_frontier(p, summary, 6, 3)
    before = copy(frontier.bounds)
    after = PC.split_deficits(p, frontier, summary, child, 6, 2, 3, 1, no_deadline)
    PC.replace_frontier!(p, frontier, summary, child, 6, 2, 3, 1, 1)
    @test frontier.bounds == PC.root_frontier(p, child, 2, 1).bounds .+
                             PC.root_frontier(p, remainder, 4, 2).bounds
    @test after == PC.violation_totals(PC.bound_violation(rule, b) for (rule, b) in zip(p.rules, frontier.bounds))
    PC.replace_frontier!(p, frontier, summary, child, 6, 2, 3, 1, -1)
    @test frontier.bounds == before
end

@testset "Recursive partitioner and budgets" begin
    p = PartitionProblem(path_graph(12), ones(Int, 12), 4; min_pop=3, max_pop=3)
    for strategy in (:uniform, :weighted, :hierarchical)
        config = PolyaCutConfig(tree_strategy=strategy, max_seconds=Inf, alpha=2.0)
        result = polyacut(Xoshiro(42), p, config)
        again = polyacut(Xoshiro(42), p, config)
        @test result.status == :feasible
        @test result.assignment == again.assignment
        @test result.diagnostics.cut_evaluations == again.diagnostics.cut_evaluations
        @test result.validation.district_populations == fill(3, 4)
        @test all(result.validation.contiguous)
        @test result.hierarchy.districts == 4
        @test result.hierarchy.population == 12
    end

    p = PartitionProblem(path_graph(4), zeros(Int, 4), 3; min_pop=0, max_pop=0,
                         region_ids=[:a, :a, :b, :b])
    @test polyacut(Xoshiro(1), p, PolyaCutConfig(region_mode=:strict)).status == :feasible
    p = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1)
    for (options, reason) in (((; max_tree_draws=0), :max_tree_draws),
                              ((; max_cut_evaluations=0), :max_cut_evaluations),
                              ((; max_seconds=0), :max_seconds))
        result = polyacut(Xoshiro(1), p, PolyaCutConfig(; options...))
        @test result.status == :exhausted
        @test result.termination == reason
        @test isnothing(result.assignment)
        @test isnothing(result.validation)
    end
    @test polyacut(Xoshiro(1), p, PolyaCutConfig(max_cut_evaluations=1)).status == :feasible
    @test_throws ArgumentError polyacut(Xoshiro(1), p, PolyaCutConfig(alpha=0))
    @test_throws ArgumentError PartitionProblem(SimpleGraph(2), [1, 1], 2; min_pop=1, max_pop=1)
    @test_throws ArgumentError PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1,
                                               conductance=(u, v) -> Inf)
    p = PartitionProblem(path_graph(2), [3, 1], 2; min_pop=2, max_pop=2)
    @test polyacut(Xoshiro(1), p).termination == :infeasible_population
    p = PartitionProblem(star_graph(4), ones(Int, 4), 2; min_pop=2, max_pop=2)
    result = polyacut(Xoshiro(1), p, PolyaCutConfig(trees_per_block=2, max_restarts=1))
    @test result.termination == :exhausted_restarts
    @test result.diagnostics.attempts == 2
    @test result.diagnostics.tree_draws == 4
    @test !isempty(result.diagnostics.difficult_blocks)
    @test isnothing(result.assignment)

    # Simulate a deadline reached during a loop-erased random walk.
    p = PartitionProblem(path_graph(8), ones(Int, 8), 2; min_pop=4, max_pop=4)
    block = PC.induced_block(p, collect(1:8), no_deadline)
    steps = Ref(0)
    expired() = (steps[] += 1) > 4 && throw(PC.SearchLimit(:max_seconds))
    @test_throws PC.SearchLimit spanning_tree(Xoshiro(1), UniformTree(), block, expired)
end

@testset "Packing with one versus two crossings" begin
    labels = vcat(fill(:west, 3), fill(:core, 7), fill(:east, 3))
    rules = Dict(:core => RegionConstraint(min_internal=2, max_crossing=1),
                 :west => RegionConstraint(max_touching=2), :east => RegionConstraint(max_touching=2))
    p = PartitionProblem(path_graph(13), ones(Int, 13), 6; min_pop=2, max_pop=3,
                         region_ids=labels, region_constraints=rules)
    twice_crossing = [1, 1, 2, 2, 3, 3, 4, 4, 4, 5, 5, 6, 6]
    two = validate_partition(p, twice_crossing)
    @test two.balanced && !two.region_feasible
    @test two.region_counts[:core] == RegionCounts(2, 2, 4)
    strict = polyacut(Xoshiro(5), p, PolyaCutConfig(region_mode=:strict, max_seconds=Inf))
    @test strict.status == :feasible
    @test strict.validation.region_counts[:core].crossing <= 1
    @test strict.validation.region_counts[:core].internal >= 2

    impossible = PartitionProblem(path_graph(4), ones(Int, 4), 2; min_pop=2, max_pop=2,
                                  region_ids=[:a, :b, :a, :b],
                                  region_constraints=Dict(:a => RegionConstraint(min_internal=1, max_crossing=0)))
    soft = polyacut(Xoshiro(1), impossible,
                   PolyaCutConfig(trees_per_block=1, max_restarts=0, max_backtracks=0))
    @test soft.status == :balanced && soft.validation.balanced
    @test soft.termination == :max_backtracks
    @test soft.diagnostics.completed_candidates[1].crossing == 2
    @test !isnothing(soft.diagnostics.time_to_first_balanced)
    @test isnothing(soft.diagnostics.time_to_first_feasible)
    strict = polyacut(Xoshiro(1), impossible, PolyaCutConfig(region_mode=:strict))
    @test strict.status == :exhausted
    @test strict.diagnostics.regional_prunes > 0
    @test isnothing(strict.assignment)
end

@testset "Backtracking retries the same tree and restores the frontier" begin
    problem = PartitionProblem(path_graph(6), [4, 2, 1, 1, 1, 1], 3; min_pop=3, max_pop=5,
        region_ids=[:a, :a, :a, :b, :b, :b],
        region_constraints=Dict(:a => RegionConstraint(min_internal=1, max_crossing=1)))
    config = PolyaCutConfig(trees_per_block=1, cuts_per_tree=20, max_restarts=0,
                            region_mode=:strict, max_seconds=Inf)
    result = polyacut(Xoshiro(5), problem, config)
    @test result.status == :feasible
    @test result.diagnostics.attempts == 1
    @test result.diagnostics.backtracks == 1
    @test result.validation.region_counts[:a] == RegionCounts(2, 0, 2)
    limited = polyacut(Xoshiro(5), problem,
        PolyaCutConfig(trees_per_block=1, cuts_per_tree=20, max_restarts=0, max_backtracks=0,
                        region_mode=:strict, max_seconds=Inf))
    @test limited.status == :exhausted
    @test limited.termination == :max_backtracks
    @test isnothing(limited.assignment)
end

@testset "Per-tree work is bounded without a clock" begin
    p = PartitionProblem(path_graph(4), [1, 1, 1, 1], 2; min_pop=2, max_pop=2)
    result = polyacut(Xoshiro(1), p,
        PolyaCutConfig(tree_strategy=:weighted, max_tree_steps=1, max_restarts=0,
                        trees_per_block=3, max_seconds=Inf))
    @test result.status == :exhausted
    @test result.diagnostics.tree_step_limit_hits == result.diagnostics.tree_draws == 3
    @test result.diagnostics.cut_evaluations == 0
end

@testset "Per-attempt backtrack budget preserves the best complete candidate" begin
    p = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1,
        region_ids=[:a, :b], region_constraints=Dict(:a => RegionConstraint(max_touching=0)))
    config = PolyaCutConfig(max_seconds=Inf, max_backtracks_per_attempt=1, max_restarts=2)
    result = polyacut(Xoshiro(42), p, config)
    @test result.status === :balanced
    @test result.validation.balanced
    @test result.termination === :exhausted_restarts
    @test result.diagnostics.attempts == 3
    @test result.diagnostics.backtracks == result.diagnostics.attempt_backtrack_limit_hits == 3

    limited = polyacut(Xoshiro(42), p,
        PolyaCutConfig(max_seconds=Inf, max_backtracks_per_attempt=1, max_restarts=2, max_backtracks=2))
    @test limited.termination === :max_backtracks
    @test limited.diagnostics.attempts == 2
    @test limited.diagnostics.attempt_backtrack_limit_hits == 1
    @test limited.status === :balanced
end

@testset "Expanded randomized attempt budget" begin
    p = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1,
        region_ids=[:a, :b], region_constraints=Dict(:a => RegionConstraint(max_touching=0)))
    # Each tree yields exactly one balanced cut with H = 1. Allow enough trees
    # per attempt to exercise the backtrack cap, including on the last attempt.
    config = PolyaCutConfig(tree_strategy=:hierarchical, trees_per_block=401, max_seconds=Inf,
        max_backtracks_per_attempt=400, max_restarts=59, max_backtracks=24_000,
        max_tree_draws=210_000)
    result = polyacut(Xoshiro(21), p, config)
    @test result.status === :balanced
    @test result.termination === :max_backtracks
    @test result.diagnostics.attempts == 60
    @test result.diagnostics.backtracks == 24_000
    @test result.diagnostics.attempt_backtrack_limit_hits == 59
    @test result.diagnostics.tree_draws == 60 * 401
    @test result.diagnostics.cut_evaluations == result.diagnostics.tree_draws
    @test result.validation.balanced
end

@testset "Regional target requires a validated complete partition" begin
    p = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1,
        region_ids=[:a, :b], region_constraints=Dict(:a => RegionConstraint(max_touching=0)))
    for target in (1, 2)
        result = polyacut(Xoshiro(1), p, PolyaCutConfig(target_regional_violation=target,
            max_seconds=Inf, max_backtracks=0))
        d = result.diagnostics
        @test result.termination === :target_regional_violation
        @test result.status === :balanced
        @test result.validation.balanced && !result.validation.region_feasible
        @test d.first_balanced_regional_violation == 1
        @test d.first_balanced_attempt == d.target_attempt == d.attempts == 1
        @test d.time_to_first_balanced == d.time_to_target_regional_violation
        @test isnothing(d.time_to_first_feasible)
        @test length(d.completed_candidates) == 1
        @test d.backtracks == 0
    end

    feasible = PartitionProblem(path_graph(2), [1, 1], 2; min_pop=1, max_pop=1)
    for target in (nothing, 0, 20)
        result = polyacut(Xoshiro(1), feasible, PolyaCutConfig(target_regional_violation=target,
            max_seconds=Inf))
        d = result.diagnostics
        @test result.status === result.termination === :feasible
        @test d.first_balanced_regional_violation == 0
        @test d.target_attempt === (isnothing(target) ? nothing : 1)
        @test d.time_to_target_regional_violation === (isnothing(target) ? nothing : d.time_to_first_feasible)
    end

    for invalid in (-1, true, 1.0, 1.5, NaN, Inf, "20", missing, big(typemax(Int128)) + 1)
        @test_throws ArgumentError PolyaCutConfig(target_regional_violation=invalid)
    end

    incomplete = PartitionProblem(path_graph(4), ones(Int, 4), 4; min_pop=1, max_pop=1)
    disconnected = PartitionProblem(star_graph(4), ones(Int, 4), 2; min_pop=2, max_pop=2)
    imbalanced = PartitionProblem(path_graph(3), [2, 2, 2], 2; min_pop=3, max_pop=3)
    for (problem, draws, reason) in ((incomplete, 1, :max_tree_draws),
            (disconnected, 2, :exhausted_restarts), (imbalanced, 2, :exhausted_restarts))
        result = polyacut(Xoshiro(1), problem, PolyaCutConfig(target_regional_violation=20,
            max_seconds=Inf, max_tree_draws=draws, trees_per_block=1, max_restarts=0))
        @test result.termination === reason
        @test result.status === :exhausted
        @test isnothing(result.assignment)
        @test isnothing(result.diagnostics.target_attempt)
        @test isempty(result.diagnostics.completed_candidates)
    end
    expired = polyacut(Xoshiro(1), p, PolyaCutConfig(target_regional_violation=20, max_seconds=0))
    @test expired.termination === :max_seconds
    @test expired.diagnostics.attempts == 0
    @test isnothing(expired.diagnostics.target_attempt)
end

struct FixedPathTree <: TreeStrategy end
PC.spanning_tree(::AbstractRNG, ::FixedPathTree, block::InducedBlock, check) = collect(0:(length(block.vertices) - 1))

struct CutDraws <: AbstractRNG
    values::Vector{Float64}
end
Random.rand(rng::CutDraws) = popfirst!(rng.values)

@testset "Regional target and incumbent across attempts" begin
    p = PartitionProblem(path_graph(4), ones(Int, 4), 2; min_pop=1, max_pop=3,
        region_ids=[:a, :a, :b, :b], region_constraints=Dict(:a => RegionConstraint(max_touching=0)))
    # Draw cut 1|234 first (H=2), then 12|34 (H=1), then repeat 1|234.
    search(; options...) = polyacut(CutDraws([0.0, 0.0, 0.0, 0.5, 0.0, 0.0]), p,
        PolyaCutConfig(; tree_strategy=FixedPathTree(), regional_lookahead=false, max_seconds=Inf,
            trees_per_block=1, cuts_per_tree=1, max_backtracks_per_attempt=0, max_restarts=2, options...))
    reached = search(target_regional_violation=1)
    @test reached.termination === :target_regional_violation
    @test reached.diagnostics.first_balanced_regional_violation == 2
    @test reached.diagnostics.first_balanced_attempt == 1
    @test reached.diagnostics.target_attempt == reached.diagnostics.attempts == 2
    @test reached.diagnostics.time_to_target_regional_violation >= reached.diagnostics.time_to_first_balanced
    @test reached.diagnostics.attempt_backtrack_limit_hits == 1

    unattained = search(target_regional_violation=0)
    @test unattained.termination === :exhausted_restarts
    @test unattained.assignment == reached.assignment
    @test unattained.diagnostics.attempts == unattained.diagnostics.attempt_backtrack_limit_hits == 3
    @test unattained.diagnostics.backtracks == 0
    @test unattained.diagnostics.tree_draws == 3
    @test [c.touching for c in unattained.diagnostics.completed_candidates] == [2, 1, 2]
    @test isnothing(unattained.diagnostics.target_attempt)
    @test isnothing(unattained.diagnostics.time_to_target_regional_violation)

    for (options, reason) in (((; max_backtracks=0), :max_backtracks),
                              ((; max_tree_draws=1), :max_tree_draws))
        limited = search(; target_regional_violation=1, options...)
        @test limited.termination === reason
        @test limited.status === :balanced
        @test limited.diagnostics.first_balanced_regional_violation == 2
        @test limited.diagnostics.tree_draws == 1
        @test isnothing(limited.diagnostics.target_attempt)
    end

    default = search()
    disabled = search(target_regional_violation=nothing)
    @test default.assignment == disabled.assignment == unattained.assignment
    @test default.termination === disabled.termination === unattained.termination
    @test default.diagnostics.attempts == disabled.diagnostics.attempts == 3
    @test isnothing(default.config.target_regional_violation)
    @test isnothing(disabled.diagnostics.target_attempt)
end
