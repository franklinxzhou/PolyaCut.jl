# Ohio House BUD handoff

The factorial pairs the same seeds 21–28 across the 20- and 60-attempt budgets, with early handoff disabled or set to `H ≤ 20`. Each task starts from the residual quotient graph and a seeded Xoshiro RNG. The adapter checks 6,830 vertices, 18,573 edges, 88 districts, total population 10,484,642, population interval `[113228, 125145]`, and the 20 large and 64 small counties. The exact graph fingerprint, quotient IDs, populations, seed, and randomized initializer provenance travel with each candidate.

A positive-score target hit exports as `balanced` with `termination=target_regional_violation`. A zero-score result exports as `feasible`. Both can be supplied to `benchmarks/anneal_ohio_seed.jl --candidate` for ingestion, score agreement, and the independent BUD hard audit. An exhausted construction with no candidate has only `result.json`.

Use `summary/runs.tsv` to join on `cell` and `seed` and locate each candidate. Use the common BUD annealing seed, schedule, and pinned environment for the paired comparisons. Allow repair to use the remainder of the 1,500-second end-to-end budget after construction, including BUD graph loading, forest creation, and audit. Count certification only when BUD's hard audit passes within that budget. `time_to_export_balanced` measures construction and assignment export, while BUD reports `certified_initialization_seconds` after audited repair.

## Grid checkout and regression job

The baseline remains available at `0f9f9a47a3569db2361efd22918704e4aee8be89`. Fetch and test the feature branch with a clean Grid checkout.

```bash
JULIA="$HOME/software/julia-1.12.6/bin/julia"
POLYA="$HOME/PolyaCut.jl"
BUD="$HOME/oh-house-sampler-bud"
GRAPH="$BUD/data/graph/house_v1/residual/graph.json"
SENATE="$HOME/oh-senate-bud-diagnostics-100m-20261027T142349Z"

git -C "$POLYA" fetch origin refs/heads/feature/early-handoff
git -C "$POLYA" switch --detach FETCH_HEAD
git -C "$POLYA" rev-parse HEAD

tests="$HOME/polyacut-runs/regression-$(date -u +%Y%m%dT%H%M%SZ)"
POLYACUT_JULIA="$JULIA" bash "$POLYA/benchmarks/submit_factorial_sge.sh" --test-only "$tests" --submit
```

The tests run inside the SGE job via `benchmarks/setup_grid.jl`. After it finishes, check `test -f "$tests/setup.ok"` and review `$tests/logs`. The [factorial benchmark guide](benchmarks.md#paired-ohio-house-factorial) gives the array submission and report locations.
