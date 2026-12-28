"""
    feasible_allocations(pop_a, pop_c, size_a, size_c, k, lower, upper)

Return all population- and cardinality-admissible district counts for side A
as an integer range. Zero population bounds and zero-population vertices are supported.
"""
function feasible_allocations(pop_a::Int, pop_c::Int, size_a::Int, size_c::Int,
                              k::Int, lower::Int, upper::Int)
    0 <= lower <= upper || throw(ArgumentError("invalid population bounds"))
    min(pop_a, pop_c, size_a, size_c) >= 0 || throw(ArgumentError("negative population or size"))
    k > 0 || throw(ArgumentError("district count must be positive"))
    return allocation_interval(pop_a, pop_c, size_a, size_c, k, lower, upper)
end

function allocation_interval(pop_a, pop_c, size_a, size_c, k, lower, upper)
    if upper == 0 && (pop_a > 0 || pop_c > 0)
        return 1:0
    end
    lo = max(1, k - size_c)
    hi = min(k - 1, size_a)
    if upper > 0
        lo = max(lo, cld(pop_a, upper))
        hi = min(hi, k - cld(pop_c, upper))
    end
    if lower > 0
        lo = max(lo, k - fld(pop_c, lower))
        hi = min(hi, fld(pop_a, lower))
    end
    return lo:hi
end

# Log masses up to a common factor, using the adjacent Beta-Binomial mass ratio.
# Start at allocation 1 because allocations 0 and k are never drawn.
function allocation_logweights(k::Int, alpha::Float64)
    logweights = zeros(Float64, k - 1)
    for a in 1:(k - 2)
        correction = log1p((2.0 * a + 1 - k) / (alpha + k - a - 1))
        logweights[a + 1] = logweights[a] + log((k - a) / (a + 1)) + correction
    end
    alpha == 1.0 && fill!(logweights, 0.0)
    return logweights
end
