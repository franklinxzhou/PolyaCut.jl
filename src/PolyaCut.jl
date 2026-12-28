module PolyaCut

using Graphs
using Random

export PartitionProblem, PolyaCutConfig, PartitionResult, PartitionNode,
       RegionConstraint, RegionCounts, RegionViolation, ValidationReport,
       ScoreWeights, CutTerms, cut_score, SearchDiagnostics, CompletedCandidate,
       DifficultBlock, TreeStrategy, UniformTree, WeightedTree, HierarchicalTree,
       InducedBlock, spanning_tree, feasible_allocations, validate_partition, polyacut

include("types.jl")
include("graph_interface.jl")
include("allocations.jl")
include("validation.jl")
include("spanning_trees.jl")
include("subtree_statistics.jl")
include("feasibility_bounds.jl")
include("cut_selection.jl")
include("diagnostics.jl")
include("recursive_partition.jl")

end
