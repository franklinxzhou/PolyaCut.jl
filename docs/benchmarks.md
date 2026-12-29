# Benchmark guide

Instantiate the benchmark environment before running local fixtures. It uses the package in the parent directory and adds JSON support to the benchmark scripts.

```sh
julia --project=benchmarks benchmarks/setup_grid.jl --test
julia --project=benchmarks benchmarks/synthetic.jl \
    --fixture grid --seeds 3 --out /tmp/polyacut-grid.json
julia --project=benchmarks benchmarks/summarize.jl /tmp/polyacut-grid.json
```

The grid fixture has cycles and several constrained regions. Use `--fixture crossings` for the smaller path example in which one region can have one or two crossing districts. Synthetic comparisons warm up the search before measuring the paired seeds. Use the same budgets and Julia environment within a comparison.

| Method | Tree strategy | Regional lookahead in soft mode |
| --- | --- | --- |
| `baseline` | Uniform Wilson | Off |
| `weighted_recursive` | Conductance-weighted Wilson | Off |
| `weighted_polyacut` | Conductance-weighted Wilson | On |
| `hierarchical_polyacut` | Hierarchical regional | On |

Each method is run with `alpha` in `{1, 2, 5}`. The weighted methods additionally use `omega` in `{1, 20, 50}`. This gives 24 configurations per seed. Keep the benchmark in soft mode when comparing lookahead on and off. Strict mode always uses the bounds for pruning. The summarizer reports both success rates and mean hitting times among successful runs. An exhausted run contributes to the denominator for success rates. Timing fields for runs that never reach a milestone are null. First-candidate violations and best-candidate violations are both recorded.

## Ohio House residual graph

The adapter targets the prepared `house_v1/residual/graph.json` from the Ohio House BUD project. It expects 6,830 quotient vertices, 18,573 simple edges, a total population of 10,484,642, and a district count of 88. It uses the statewide population interval `[113228, 125145]` from the statewide ideal `11799448 / 99`.

The JSON adapter reads `id`, `POP20`, and `COUNTY` from the node records and the neighbor `id` from the corresponding adjacency rows. The graph loader shared from Grid confirms that the vertex order is zero-based throughout the source file. The adapter checks that rows are in canonical quotient-ID order and that undirected adjacency is symmetric. Physical edge lengths are independent of conductance. The weighted benchmark uses unit conductance within counties and `1/omega` between counties. It treats contraction vertices as indivisible and ignores enacted labels.

County thresholds and required packing are computed from the exact statewide ideal. For each county above 105% of ideal, the minimum internal count is the floor of its population divided by the ideal, and the crossing limit is one. Below 95% of ideal, the total touching limit is two. The residual input is expected to contain 20 large counties and 64 small counties. These match the default independent BUD county audit in the supplied Grid source.

Pass the prepared graph with `--graph` to run one configuration.

```sh
julia --project=benchmarks benchmarks/ohio_house.jl \
    --graph "$HOME/oh-house-sampler-bud/data/graph/house_v1/residual/graph.json" \
    --out /path/to/new-run --method hierarchical_polyacut --seed 1 --alpha 2
```

The output directory includes `result.json` for every completed search. A complete candidate adds a two-column `assignment.tsv` and an `assignment.json` keyed by stringified quotient IDs. Metadata includes the SHA-256 of the exact input bytes, seed, RNG, configuration, validation results, regional violations, runtime, and PolyaCut provenance. Search time starts inside the solver. The construction timer includes graph loading and search, with any compilation incurred there. The process startup and the result write are outside that timer.

Pass `--target-regional-violation 20` to stop at the first audited complete candidate with `H ≤ 20`. `time_to_export_balanced` measures from the start of graph loading through writing both assignment files in the staging directory. The result JSON write and atomic publication follow. This field is null when the run produces no assignment. The first-balanced and target times use the solver clock.

| Metadata status | Use in the BUD workflow |
| --- | --- |
| `feasible` | Candidate passed the PolyaCut audit. Run the independent BUD hard audit for certification. |
| `balanced` | Candidate passed the PolyaCut population and connectivity audit. Use the exact county violations to track repair during annealing. |
| `exhausted` | Only diagnostics are available. |

### BUD handoff

`benchmarks/anneal_ohio_seed.jl` takes an existing PolyaCut result directory and uses the Ohio BUD project's pinned Julia environment. It checks the graph fingerprint, quotient IDs, population bounds, and BUD's independent audit. It then draws district forests from the supplied assignment and uses the existing BUD step, initialization energy, and certification functions.

It writes a separate `status.json` with the initial and best scores, original PolyaCut configuration and seed, and Julia and CycleWalk versions. It also records forest-construction and annealing time. Once the full BUD audit certifies a seed, `certified_initialization_seconds` includes the recorded PolyaCut construction time and the entire BUD handoff and repair. A certified run writes `seed.tsv` and `seed.json`. Exhausted runs retain `best_candidate.tsv` and the trace for diagnosis.

On Duke Grid, submit the repair with the exact Julia executable and project used for the Ohio BUD jobs. Use the same annealing seed and schedule as a matched MFR run for a direct comparison.

```sh
qsub -terse -S /bin/bash -N polyacut_bud_repair -l h_rt=00:25:00 -l h_vmem=4G \
    benchmarks/worker_sge.sh repair "$PWD" "$HOME/polyacut-runs/residual-bud-repair" \
    /path/to/julia /path/to/pinned-bud-project \
    --bud-root "$HOME/oh-house-sampler-bud" \
    --candidate "$HOME/polyacut-runs/residual-restarts/task-22" \
    --seed 1
```

To continue from a finalized exhausted repair, pass `--resume-from` with its output directory in place of `--candidate`. Use a fresh output directory and supply the RNG seed for the new stage. The driver audits the saved `best_candidate.tsv`, checks that its score matches the previous report, draws a fresh set of district trees, and starts a new annealing schedule. The status file carries over the PolyaCut assignment provenance and cumulative steps and times. The certified time includes the original construction and all preceding repair stages.

## Duke Grid

The submission script defaults to a dry run. Run it from a checkout available on the compute nodes. Set `POLYACUT_JULIA` if Julia 1.12 is unavailable as `julia` on the Grid. The setup job instantiates the benchmarks environment and checks the matrix size. The dependent array runs one configuration and seed per task. The login node only submits jobs and prepares log paths.

```sh
graph="$HOME/oh-house-sampler-bud/data/graph/house_v1/residual/graph.json"
run="$HOME/polyacut-runs/residual-pilot"
POLYACUT_TASK_RANGE=22-22 bash benchmarks/submit_sge.sh "$graph" "$run"
```

Task 22 uses the hierarchical strategy with `alpha=1` and the first seed. Add `--submit` to launch the setup job and this single-task smoke run. Omit `POLYACUT_TASK_RANGE` for a full array. Defaults are three seeds starting at 1, four concurrent tasks, a cooperative 120-second search budget, and a 20-minute SGE job limit per array task. Set `POLYACUT_FIRST_SEED`, `POLYACUT_SEEDS`, `POLYACUT_CONCURRENCY`, `POLYACUT_MAX_SECONDS`, or `POLYACUT_JOB_WALLTIME` to adjust them. Use a fresh run directory for each submission.

To investigate a run that spends its backtrack budget in one attempt, pass search options after `--`. This example keeps the task and seed fixed and allows up to 20 attempts within the shared time and work limits.

```sh
POLYACUT_TASK_RANGE=22-22 bash benchmarks/submit_sge.sh \
    "$graph" "$HOME/polyacut-runs/residual-restarts" --submit -- \
    --max-backtracks-per-attempt 400 --max-restarts 19 \
    --max-backtracks 8000 --max-tree-draws 70000
```

The result fields `attempts` and `attempt_backtrack_limit_hits` show how often search restarted and how often it hit the per-attempt limit.

For up to 60 randomized attempts, set `POLYACUT_MAX_SECONDS=240` and use
`--max-backtracks-per-attempt 400 --max-restarts 59 --max-backtracks 24000 --max-tree-draws 210000`.
All global work limits apply across attempts. The last attempt can end at the global backtrack limit, which takes precedence when both backtrack limits are reached together.

Summarize the completed `result.json` files from the run directory. Compare the number of reports with the array size because scheduler failures have no search report. First verify graph loading and assignment interoperability with a single task. Then compare the four methods under common budgets and paired seeds. Use the BUD handoff to measure total time to a certified seed alongside MFR plus annealing.

## Paired Ohio House factorial

| Cell | Attempts | Total backtracks | Tree draws | Search seconds | Early handoff |
| --- | ---: | ---: | ---: | ---: | --- |
| A | 20 | 8,000 | 70,000 | 120 | Disabled |
| B | 20 | 8,000 | 70,000 | 120 | H ≤ 20 |
| C | 60 | 24,000 | 210,000 | 240 | Disabled |
| D | 60 | 24,000 | 210,000 | 240 | H ≤ 20 |

All cells use hierarchical trees in soft mode with `alpha=1`, `temperature=1`, `omega=1`, and 400 backtracks per attempt. The other work limits are held fixed. Tasks 1–4 are cells A–D at seed 21, then the pattern repeats through seed 28. Seed 1 and seeds 11–18 are outside this evaluation.

After the Grid regression job has produced `setup.ok`, submit using the variables in the [BUD handoff note](ohio-bud-handoff.md). The script defaults to a dry run. Adding `--submit` queues an SGE setup and test job, a dependent array with at most four concurrent tasks by default, and a dependent summary job. Use a new directory for every submission. Set `POLYACUT_TASK_RANGE=2-2` for a single cell B smoke test.

```bash
run="$HOME/polyacut-runs/factorial-21-28-$(date -u +%Y%m%dT%H%M%SZ)"
POLYACUT_JULIA="$JULIA" bash "$POLYA/benchmarks/submit_factorial_sge.sh" "$GRAPH" "$run" --submit
```

`summary/cells.tsv` reports balanced success, mean export time and exported `H` among balanced runs, work counters, termination counts, and assignment diversity. Diversity is the number of distinct label-invariant partitions and the mean fraction of vertex pairs whose co-districting differs between two assignments in the same cell. `summary/runs.tsv` contains every planned task, including missing reports, and the candidate paths needed for paired BUD repair. The cell success rate uses reported searches as its denominator. Check `missing_reports` before making the primary comparison. For the 1,500-second outcome, count all planned runs in each cell and use BUD's independently audited certification and end-to-end time.
