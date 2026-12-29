# Algorithm reference

## Problem and integer arithmetic

A `PartitionProblem` snapshots a nonempty connected undirected simple Graphs.jl graph on vertices `1:n`. Populations are nonnegative integers with an `Int`-representable total. Edge conductances are positive finite floating-point values evaluated once per edge. Optional categorical labels assign each vertex to one region. The output assigns every vertex to exactly one of $K$ nonempty districts.

Given the population $P_A$ and size $n_A$ of one subtree and $P_C,n_C$ of its complement, the admissible allocation range for $A$ is

```math
a_{\min}=\max\{1,k-n_C,\lceil P_A/U\rceil,k-\lfloor P_C/L\rfloor\},\qquad
a_{\max}=\min\{k-1,n_A,\lfloor P_A/L\rfloor,k-\lceil P_C/U\rceil\}.
```

The implementation uses integer ceiling and floor division. When $L=0$, the two terms involving division by $L$ are omitted. When $U=0$, only zero-population components are admissible and the upper-population terms are omitted. A terminal block has one district and is admissible only within the same population bounds. A block that passes these arithmetic tests can still have no feasible connected partition.

The depth-first preorder of a rooted tree places a subtree in one consecutive range. A single reverse traversal computes subtree sizes, populations, and sparse dictionaries of regional population and vertex count. Complement summaries are obtained by subtraction. Induced adjacency is built for the current block and reused across its tree draws.

## Tree construction and conditional draws

Wilson's algorithm grows each tree using loop-erased random walks. Uniform walks select a neighbor uniformly. Weighted walks select a neighbor in proportion to conductance. With symmetric conductances, the resulting tree mass is proportional to the product of its conductances.

The hierarchical strategy first finds connected components of each regional label in the current induced graph. With $m$ components, it draws $m$ internal uniform spanning trees, draws a uniform spanning tree on the simple quotient of components, and then picks a concrete original edge uniformly for each quotient-tree edge. Every spanning tree needs at least $m-1$ edges between these components, and this strategy uses exactly that many. Components of the same label may be disconnected. The hierarchical tree distribution generally differs from a weighted Wilson distribution. With no labels, hierarchical uses uniform Wilson.

For a given tree, the first draw has the following distribution.

```math
\Pr(a\mid T) \propto \operatorname{BetaBinomial}(a;k,\alpha,\alpha)
\quad\text{over supported }a\in\{1,\ldots,k-1\},
\qquad
\Pr(e\mid a,T) \propto \exp[-S(e,a)/\tau].
```

The allocation marginal is independent of the number of available edges for an allocation. The algorithm computes relative allocation log masses by recurrence and normalizes after subtracting the maximum log weight. Edge draws subtract the minimum score before dividing by temperature. After a failed attempt, the selected edge and allocation pair is removed, and the next draw uses the remaining support. The same edge can still be tried with a different allocation. In strict mode, only cuts that pass the necessary regional bounds enter the support. If the global cut-evaluation budget interrupts enumeration, only the pairs evaluated so far remain available.

## Regional feasibility bounds

For region $c$ and frontier block $B$, let $p_{c,B}$ and $n_{c,B}$ be the population and vertex count of its piece in the block. Let $k_B$ be the block's district budget. A region absent from a block contributes zero to every bound.

- **Packing.** The number wholly inside is bounded above by $k_B$, by $n_{c,B}$, and, when $L>0$, by `fld(p[c,B], L)`. If the block contains outside territory, the bound is also at most $k_B-1$.
- **Crossing.** If the piece occurred in zero crossing districts, it would have to be a union of some positive number of whole districts. The required number must be at least `max(1, cld(p[c,B], U))` when $U>0$, and at most the packing upper bound. An empty interval forces at least one crossing within the block. With $U=0$, a zero-population piece requires at least one district. A zero-population piece forces a crossing when $L>0$.
- **Touching.** Each frontier block with at least one vertex in the region forces at least one touching district. Different frontier blocks contribute to different eventual districts.

The three bounds are exact for a completed single-district block. They add across blocks since each future district belongs to only one frontier block. The packing deficit is the positive part of the required minimum minus the summed upper bound. Crossing and touching deficits are the positive parts of their summed lower bounds minus the permitted maxima. The bounds of both child blocks replace the parent contribution when testing a cut. The replacement is reversed on backtracking, and completed leaves keep contributing throughout. A connected, balanced descendant may still be impossible when all three deficits vanish.

## Cut score and extensions

`ScoreWeights` adds five terms with independently configurable nonnegative weights. Packing, crossing, and touching use the predicted full-frontier deficit totals. Fragmentation is the number of regional labels with at least one vertex on each side of the proposed cut. Balance is `abs(population_share_of_A - district_share_of_A)` and is zero for a zero-population block. The default weights are `(1,1,1,0,0)`. Set `regional_lookahead=false` to zero the three deficit terms in scoring. Strict mode still uses them for pruning.

A custom scoring callable receives `CutTerms` and returns a finite scalar. A custom tree strategy subtypes `TreeStrategy` and adds `spanning_tree(rng, strategy, block::InducedBlock, check)`, returning one parent index per local vertex, with zero for the root. `block.vertices` maps local indices to original vertex IDs. The solver checks tree validity before using it. The strategy should call `check()` periodically to honor work and time limits.

## Search limits and results

| Setting | Meaning |
| --- | --- |
| `trees_per_block` | Tree draws per invocation of a recursive block. |
| `cuts_per_tree` | Selected edge and allocation pairs attempted on a tree. |
| `max_tree_draws` | Tree draws across the whole search. An interrupted draw counts. |
| `max_tree_steps` | Work checks during a single tree draw, including random-walk steps. Bounds a draw even with the clock disabled. |
| `max_cut_evaluations` | Admissible edge and allocation pairs scored or checked for pruning across the whole search. |
| `max_backtracks` | Number of failed proposals after which the search may continue. |
| `max_backtracks_per_attempt` | Optional cap on backtracks within one attempt. Hitting it ends that attempt and starts a fresh root split if global work and restart budgets remain. The best complete candidate carries over. |
| `max_seconds` | Cooperative wall-clock limit. Checks occur inside tree generation and candidate scoring. An assembled candidate's audit may finish after a check would expire. |
| `max_restarts` | Additional randomized attempts after the initial attempt, sharing the global budgets and advancing the supplied RNG. |
| `target_regional_violation` | Optional nonnegative integer threshold representable as `Int128`. Defaults to `nothing`. Zero requires regional feasibility. |

An independent audit verifies that each vertex has a valid district label and that the requested districts are all nonempty, contiguous, and within the population bounds. It recomputes regional incidence and sums the exact packing, crossing, and touching violations to obtain `H`. Soft mode keeps the audited complete assignment with the smallest `H`, breaking ties by first discovery. Cut-scoring weights influence the proposals while the incumbent uses the audited `H`. A search that runs out of work or time returns the incumbent if available.

Search always stops on a fully feasible assignment with `:feasible` termination. With a positive target, it can also stop on an audited assignment with `0 < H ≤ target_regional_violation`, returning `:balanced` with termination `:target_regional_violation`. Strict mode continues to require regional feasibility. Target evaluation occurs at the complete-assignment audit. When a configured target is met, including by a feasible assignment, `diagnostics.time_to_target_regional_violation` and `diagnostics.target_attempt` record the milestone. `first_balanced_regional_violation`, `time_to_first_balanced`, and `first_balanced_attempt` record the first balanced candidate. Attempt indices start at one and unreached milestones are `nothing`. The length of `completed_candidates` counts all audited balanced candidates, including repeat discoveries.

The hierarchy records populations, sizes, district counts, and final labels. The diagnostic split counters track applied cuts and failed tree or candidate attempts. The diagnostic depth is the depth in the partition hierarchy, with root depth zero. Up to 32 representative difficult blocks retain sizes, populations, district budgets, depths, and labels.

Pass an explicit RNG and keep its seed, Julia version, package versions, graph, and configuration to replay a run. With `max_seconds=Inf`, finite work limits avoid clock-dependent decisions. Spanning-tree draws use floating-point transition probabilities, so extremely disparate conductances can consume the per-tree work budget. Stopping individual draws at a work or time limit can affect the distribution of the trees that finish. The depth-first implementation retains the active tree statistics along the search path and uses a recursive search stack. Sizes well beyond the Ohio benchmark may require profiling memory and recursion depth.
