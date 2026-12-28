function region_violation(rule::RegionConstraint, counts::RegionCounts)
    return RegionViolation(
        max(0, rule.min_internal - counts.internal),
        isnothing(rule.max_crossing) ? 0 : max(0, counts.crossing - rule.max_crossing),
        isnothing(rule.max_touching) ? 0 : max(0, counts.touching - rule.max_touching),
    )
end

violation_totals(violations) = mapreduce(
    v -> (Int128(v.packing), Int128(v.crossing), Int128(v.touching)),
    (x, y) -> x .+ y, violations; init=(Int128(0), Int128(0), Int128(0)),
)

"""
    validate_partition(problem, assignment)

Audit the entire assignment from the graph and vertex data. Labels must be in
`1:problem.districts`. Regional incidence uses territory, including zero-population vertices.
"""
function validate_partition(problem::PartitionProblem{R}, assignment::AbstractVector) where {R}
    k = problem.districts
    n = length(problem.populations)
    pops = zeros(Int, k)
    sizes = zeros(Int, k)
    pop_ok = falses(k)
    contiguous = falses(k)
    counts = Dict{R,RegionCounts}()
    violations = Dict{R,RegionViolation}()
    valid = length(assignment) == n && all(d -> d isa Integer && 1 <= d <= k, assignment)
    valid || return ValidationReport(false, false, false, pops, sizes, pop_ok,
                                     contiguous, counts, violations)
    starts = zeros(Int, k)
    memberships = [Set{Int}() for _ in 1:k]
    for (v, d) in enumerate(assignment)
        sizes[d] += 1
        pops[d] += problem.populations[v]
        starts[d] = v
        isempty(problem.regions) || push!(memberships[d], problem.regions[v])
    end
    visited = falses(n)
    stack = Int[]
    internal = zeros(Int, length(problem.labels))
    crossing = similar(internal)
    fill!(crossing, 0)
    for d in 1:k
        sizes[d] == 0 && continue
        pop_ok[d] = problem.min_pop <= pops[d] <= problem.max_pop
        v = starts[d]
        visited[v] = true
        push!(stack, v)
        reached = 0
        while !isempty(stack)
            u = pop!(stack)
            reached += 1
            for w in problem.adjacency[u]
                if !visited[w] && assignment[w] == d
                    visited[w] = true
                    push!(stack, w)
                end
            end
        end
        contiguous[d] = reached == sizes[d]
        regions = memberships[d]
        for r in regions
            if length(regions) == 1
                internal[r] += 1
            else
                crossing[r] += 1
            end
        end
    end
    for (r, label) in enumerate(problem.labels)
        c = RegionCounts(internal[r], crossing[r], internal[r] + crossing[r])
        counts[label] = c
        violations[label] = region_violation(problem.rules[r], c)
    end
    balanced = all(pop_ok) && all(contiguous)
    return ValidationReport(balanced, balanced && iszero(sum(violation_totals(values(violations)))),
                            true, pops, sizes, pop_ok, contiguous, counts, violations)
end
