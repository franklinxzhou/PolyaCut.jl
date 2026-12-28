# The fields are an upper bound for internal districts, and lower bounds
# for crossing and touching districts, respectively.
struct RegionBound
    internal::Int
    crossing::Int
    touching::Int
end

Base.:+(a::RegionBound, b::RegionBound) =
    RegionBound(a.internal + b.internal, a.crossing + b.crossing, a.touching + b.touching)
Base.:-(a::RegionBound, b::RegionBound) =
    RegionBound(a.internal - b.internal, a.crossing - b.crossing, a.touching - b.touching)
const EMPTY_BOUND = RegionBound(0, 0, 0)

function block_bound(piece::RegionPiece, size, k, lower, upper)
    piece.vertices == 0 && return EMPTY_BOUND
    outside = piece.vertices != size
    k == 1 && return outside ? RegionBound(0, 1, 1) : RegionBound(1, 0, 1)
    capacity = min(k - outside, piece.vertices)
    internal = lower == 0 ? capacity : min(capacity, fld(piece.population, lower))
    minimum = upper == 0 ? 1 : max(1, cld(piece.population, upper))
    crossing = minimum > internal || (upper == 0 && piece.population > 0)
    return RegionBound(internal, Int(crossing), 1)
end

function bound_violation(rule, bound)
    return region_violation(rule, RegionCounts(bound.internal, bound.crossing, bound.touching))
end

as_totals(v::RegionViolation) = (Int128(v.packing), Int128(v.crossing), Int128(v.touching))

struct Frontier
    bounds::Vector{RegionBound}
    deficits::NTuple{3,Int128}
end

function root_frontier(problem, summary, size, k)
    bounds = fill(EMPTY_BOUND, length(problem.rules))
    for (r, piece) in summary
        bounds[r] = block_bound(piece, size, k, problem.min_pop, problem.max_pop)
    end
    deficits = violation_totals(bound_violation(rule, bound) for (rule, bound) in zip(problem.rules, bounds))
    return Frontier(bounds, deficits)
end

function bound_change(problem, piece, child, size, size_a, k, a)
    lower, upper = problem.min_pop, problem.max_pop
    return block_bound(child, size_a, a, lower, upper) +
           block_bound(piece - child, size - size_a, k - a, lower, upper) -
           block_bound(piece, size, k, lower, upper)
end

function split_deficits(problem, frontier, summary, child, size, size_a, k, a, check)
    deficits = frontier.deficits
    for (r, piece) in summary
        check()
        delta = bound_change(problem, piece, get(child, r, EMPTY_PIECE), size, size_a, k, a)
        delta == EMPTY_BOUND && continue
        current = frontier.bounds[r]
        deficits = deficits .- as_totals(bound_violation(problem.rules[r], current))
        deficits = deficits .+ as_totals(bound_violation(problem.rules[r], current + delta))
    end
    return deficits
end

function replace_frontier!(problem, frontier, summary, child, size, size_a, k, a, sign)
    for (r, piece) in summary
        delta = bound_change(problem, piece, get(child, r, EMPTY_PIECE), size, size_a, k, a)
        current = frontier.bounds[r]
        frontier.bounds[r] = sign == 1 ? current + delta : current - delta
    end
    return nothing
end
