using Graphs
using JSON
using PolyaCut
using Random

const METHODS = (
    baseline=(tree=:uniform, lookahead=false),
    weighted_recursive=(tree=:weighted, lookahead=false),
    weighted_polyacut=(tree=:weighted, lookahead=true),
    hierarchical_polyacut=(tree=:hierarchical, lookahead=true),
)

function benchmark_matrix()
    return [
        (method=method, alpha=alpha, omega=omega)
        for method in keys(METHODS) for alpha in (1.0, 2.0, 5.0)
        for omega in (METHODS[method].tree === :weighted ? (1.0, 20.0, 50.0) : (1.0,))
    ]
end

function method_config(method::Symbol; alpha=2.0, options...)
    haskey(METHODS, method) || throw(ArgumentError("unknown method: $method"))
    settings = METHODS[method]
    return PolyaCutConfig(; tree_strategy=settings.tree, regional_lookahead=settings.lookahead,
                          alpha, options...)
end

function county_conductance(labels, omega)
    isfinite(omega) && omega >= 1 || throw(ArgumentError("omega must be finite and at least 1"))
    return (u, v) -> labels[u] == labels[v] ? 1.0 : 1.0 / omega
end

function cli_args(args, allowed)
    iseven(length(args)) || throw(ArgumentError("pass a value for every option"))
    options = Dict{String,String}()
    for i in 1:2:length(args)
        flag = args[i]
        flag in allowed || throw(ArgumentError("unknown option: $flag"))
        haskey(options, flag) && throw(ArgumentError("duplicate option: $flag"))
        options[flag] = args[i + 1]
    end
    return options
end

function required_arg(options, key)
    haskey(options, key) || throw(ArgumentError("$key is required"))
    return options[key]
end

function config_options(options)
    attempt_limit = get(options, "--max-backtracks-per-attempt", nothing)
    target = get(options, "--target-regional-violation", nothing)
    return (;
        region_mode=Symbol(get(options, "--mode", "soft")),
        target_regional_violation=isnothing(target) ? nothing : parse(Int128, target),
        temperature=parse(Float64, get(options, "--temperature", "1")),
        trees_per_block=parse(Int, get(options, "--trees-per-block", "8")),
        cuts_per_tree=parse(Int, get(options, "--cuts-per-tree", "8")),
        max_tree_draws=parse(Int, get(options, "--max-tree-draws", "10000")),
        max_tree_steps=parse(Int, get(options, "--max-tree-steps", "5000000")),
        max_cut_evaluations=parse(Int, get(options, "--max-cut-evaluations", "2000000")),
        max_backtracks=parse(Int, get(options, "--max-backtracks", "1000")),
        max_backtracks_per_attempt=isnothing(attempt_limit) ? nothing : parse(Int, attempt_limit),
        max_seconds=parse(Float64, get(options, "--max-seconds", "120")),
        max_restarts=parse(Int, get(options, "--max-restarts", "2")),
    )
end

function fields_dict(value)
    result = Dict{String,Any}()
    for key in fieldnames(typeof(value))
        field = getproperty(value, key)
        result[string(key)] = if field isa Symbol
            string(field)
        elseif field isa AbstractFloat && !isfinite(field)
            string(field)
        elseif field isa ScoreWeights
            fields_dict(field)
        else
            field
        end
    end
    return result
end

function run_metrics(result)
    d = result.diagnostics
    report = result.validation
    first_balanced = isempty(d.completed_candidates) ? nothing : fields_dict(first(d.completed_candidates))
    return Dict(
        "status" => string(result.status),
        "termination" => string(result.termination),
        "balanced" => result.status in (:balanced, :feasible),
        "region_feasible" => result.status === :feasible,
        "search_seconds" => d.runtime_seconds,
        "time_to_first_balanced" => d.time_to_first_balanced,
        "time_to_first_feasible" => d.time_to_first_feasible,
        "first_balanced" => first_balanced,
        "first_balanced_regional_violation" => d.first_balanced_regional_violation,
        "first_balanced_attempt" => d.first_balanced_attempt,
        "target_regional_violation" => result.config.target_regional_violation,
        "target_regional_violation_attained" => !isnothing(d.target_attempt),
        "time_to_target_regional_violation" => d.time_to_target_regional_violation,
        "target_attempt" => d.target_attempt,
        "balanced_candidates" => length(d.completed_candidates),
        "best_regional_violation" => isnothing(report) ? nothing : sum(
            Int128(v.packing) + v.crossing + v.touching for v in values(report.region_violations); init=Int128(0)),
        "attempts" => d.attempts,
        "tree_draws" => d.tree_draws,
        "tree_step_limit_hits" => d.tree_step_limit_hits,
        "cut_evaluations" => d.cut_evaluations,
        "successful_splits" => d.successful_splits,
        "failed_splits" => d.failed_splits,
        "backtracks" => d.backtracks,
        "attempt_backtrack_limit_hits" => d.attempt_backtrack_limit_hits,
        "regional_prunes" => d.regional_prunes,
        "max_depth" => d.max_depth,
        "difficult_blocks" => fields_dict.(d.difficult_blocks),
        "completed_candidates" => fields_dict.(d.completed_candidates),
    )
end

function write_json(path, value)
    open(path, "w") do io
        JSON.print(io, value, 2)
        println(io)
    end
end
