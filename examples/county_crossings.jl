using Graphs
using PolyaCut
using Random

regions = vcat(fill(:west, 3), fill(:core, 7), fill(:east, 3))
rules = Dict(:core => RegionConstraint(min_internal=2, max_crossing=1),
             :west => RegionConstraint(max_touching=2),
             :east => RegionConstraint(max_touching=2))
problem = PartitionProblem(path_graph(13), ones(Int, 13), 6; min_pop=2, max_pop=3,
                           region_ids=regions, region_constraints=rules)
config = PolyaCutConfig(alpha=2, tree_strategy=:hierarchical, region_mode=:strict)
result = polyacut(Xoshiro(5), problem, config)
@assert result.status === :feasible
@show result.assignment result.validation.district_populations result.validation.region_counts
