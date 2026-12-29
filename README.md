# PolyaCut.jl

PolyaCut constructs randomized partitions of a connected graph into a specified number of contiguous, population-balanced districts. Vertices are indivisible, so the same interface works with a graph of original units or with a prepared quotient graph. Optional regional rules govern how many districts may cross or touch a region and how many must lie wholly within it.

## Quick start

Requires Julia 1.12 or later and Graphs.jl. Run the package tests from the repository root.

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.test()'
```

```julia
using Graphs, PolyaCut, Random

problem = PartitionProblem(
    path_graph(12), fill(1, 12), 4;
    min_pop=3, max_pop=3,
    region_ids=vcat(fill(:west, 6), fill(:east, 6)),
    region_constraints=Dict(
        :west => RegionConstraint(min_internal=2, max_crossing=0),
        :east => RegionConstraint(min_internal=2, max_touching=2),
    ),
)
config = PolyaCutConfig(alpha=2, tree_strategy=:hierarchical, region_mode=:strict)
result = polyacut(Xoshiro(42), problem, config)

@assert result.status === :feasible
@show result.assignment
@show result.validation.district_populations
@show result.validation.region_counts
```

Use `validate_partition(problem, assignment)` to audit any assignment with labels from `1` through the requested district count. [The crossing example](examples/county_crossings.jl) shows a region that needs several packed districts and allows only one crossing.

## How the construction works

1. Draw a spanning tree inside the current connected block. One postorder pass computes each subtree's population, cardinality, and sparse regional summaries.
2. For a cut with side populations $P_A$ and $P_C$, enumerate integer allocations $a$ satisfying $aL \le P_A \le aU$ and $(k-a)L \le P_C \le (k-a)U$, where $k$ is the block's district budget. Each child must receive at least one district and have enough vertices for its allocation.
3. Draw $a$ from a symmetric Beta-Binomial with parameters $k,\alpha,\alpha$, restricted to allocations supported by the available cuts. Given $a$, draw a cut with probability proportional to $\exp(-S/\tau)$, where $S$ is its score and $\tau$ is the temperature.
4. Replace the block with its children and recurse. When a branch fails, restore the frontier and try another cut of the same tree within the configured work limits.

For each region, the frontier bounds the number of future wholly contained districts from above and the number of future crossing and touching districts from below. The frontier includes finished districts and counts zero-population territory. Strict mode prunes when these bounds already imply a violation. Soft mode uses the deficits to score cuts and can return the best complete balanced candidate it found.

`alpha=1` gives uniform allocation weights over the supported counts. Smaller positive values favor unequal splits, and larger values favor balanced splits. This branching rule is inspired by Pólya trees. The full construction is a heuristic initializer whose output distribution depends on the graph, search settings, and backtracking. It does not provide a sampling distribution for production ensembles.

## Results and tree strategies

| Status | Meaning |
| --- | --- |
| `:feasible` | The independent audit passed population, contiguity, and all configured regional rules. |
| `:balanced` | The independent audit passed population and contiguity. The regional violations in `result.validation` remain. |
| `:exhausted` | The search returned no assignment. Inspect `result.termination` and `result.diagnostics`. |

For a workflow that repairs regional violations downstream, set `target_regional_violation=20` in `PolyaCutConfig`. The search can then hand off the first independently validated complete partition whose total regional violation is at most 20. A positive-score handoff has status `:balanced` and termination `:target_regional_violation`. A zero-score partition has status and termination `:feasible`. Omit the keyword or pass `nothing` for the default search behavior.

- `:uniform` draws Wilson uniform spanning trees.
- `:weighted` draws Wilson trees with mass proportional to the product of edge conductances. Supply a positive `conductance=(u,v) -> weight` callback to `PartitionProblem`.
- `:hierarchical` draws uniform trees within each connected regional component, then a uniform tree of the simple component quotient, then a uniform original edge for each selected quotient edge. It uses the minimum number of edges between regional components.

See [the algorithm reference](docs/algorithm.md) for the exact feasibility bounds, scoring, diagnostics, and extension API. See [the benchmark guide](docs/benchmarks.md) for synthetic comparisons, Ohio House input and output, and Duke Grid submission.

### Checkout paths on macOS

Julia uses colons as load-path separators on Unix, including macOS. For a checkout whose path contains a colon, point Julia at a colon-free symlink to that checkout.

```sh
ln -s "$PWD" /tmp/polyacut-checkout
cd /tmp
JULIA_PKG_PRECOMPILE_AUTO=0 julia --project=/tmp/polyacut-checkout \
    -e 'using Pkg; Pkg.instantiate(); Pkg.test()'
```

For the benchmark environment, use `--project=/tmp/polyacut-checkout/benchmarks` and the script path under that symlink.
