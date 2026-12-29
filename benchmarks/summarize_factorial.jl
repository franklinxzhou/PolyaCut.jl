include("ohio_factorial.jl")

function read_factorial_run(root, task)
    spec = factorial_task(task)
    candidate_dir = joinpath(root, "task-$task")
    path = joinpath(candidate_dir, "result.json")
    isfile(path) || return (; task, spec, candidate_dir, report=nothing, assignment=nothing)
    report = JSON.parsefile(path)
    report["seed"] == string(spec.seed) && report["method"] == string(FACTORIAL_SETTINGS.method) &&
        report["omega"] == FACTORIAL_SETTINGS.omega || throw(ArgumentError("unexpected seed or method in $path"))
    expected = method_config(FACTORIAL_SETTINGS.method; alpha=FACTORIAL_SETTINGS.alpha, spec.options...)
    report["configuration"] == fields_dict(expected) || throw(ArgumentError("unexpected configuration in $path"))

    assignment = if report["balanced"]
        isfile(joinpath(candidate_dir, "assignment.tsv")) || throw(ArgumentError("missing assignment TSV for task $task"))
        data = JSON.parsefile(joinpath(candidate_dir, "assignment.json"))
        n = sum(report["validation"]["district_sizes"])
        length(data) == n || throw(ArgumentError("wrong number of quotient IDs for task $task"))
        labels = Dict{Int,Int}()
        [get!(() -> length(labels) + 1, labels, data[string(id)]) for id in 0:(n - 1)]
    else
        nothing
    end
    return (; task, spec, candidate_dir, report, assignment)
end

function pair_disagreement(a, b)
    n = length(a)
    length(b) == n || throw(ArgumentError("assignments have different vertex counts"))
    n <= 1 && return 0.0
    counts_a, counts_b = zeros(Int, maximum(a)), zeros(Int, maximum(b))
    shared = zeros(Int, length(counts_a), length(counts_b))
    for (i, j) in zip(a, b)
        counts_a[i] += 1
        counts_b[j] += 1
        shared[i, j] += 1
    end
    pairs(x) = x * (x - 1) ÷ 2
    return (sum(pairs, counts_a) + sum(pairs, counts_b) - 2 * sum(pairs, shared)) / pairs(n)
end

tsv_row(io, values) = println(io, join((isnothing(v) ? "NA" : string(v) for v in values), '\t'))
mean_or_nothing(values) = isempty(values) ? nothing : sum(values) / length(values)

function write_factorial_runs(io, runs)
    fields = ("status", "termination", "balanced", "graph_sha256", "search_seconds",
        "construction_seconds_including_graph_load", "time_to_export_balanced", "best_regional_violation",
        "time_to_first_balanced", "first_balanced_regional_violation", "first_balanced_attempt",
        "target_regional_violation", "target_regional_violation_attained", "time_to_target_regional_violation",
        "target_attempt", "attempts", "backtracks", "tree_draws", "attempt_backtrack_limit_hits",
        "balanced_candidates")
    tsv_row(io, ("task", "cell", "seed", "assignment_directory", fields...))
    for run in runs
        prefix = (run.task, run.spec.cell, run.spec.seed, isnothing(run.assignment) ? nothing : run.candidate_dir)
        if isnothing(run.report)
            tsv_row(io, (prefix..., "missing_report", fill(nothing, length(fields) - 1)...))
        else
            tsv_row(io, (prefix..., (run.report[field] for field in fields)...))
        end
    end
end

function write_factorial_cells(io, runs)
    tsv_row(io, ("cell", "expected_runs", "reported_runs", "missing_reports", "balanced_runs", "balanced_rate_reported",
        "mean_seconds_to_export_balanced", "mean_exported_h", "mean_seconds_to_first_balanced", "mean_tree_draws",
        "mean_backtracks", "mean_attempts", "termination_counts", "distinct_assignments", "mean_pair_disagreement"))
    for cell in keys(FACTORIAL_CELLS)
        observed = [run for run in runs if run.spec.cell === cell && !isnothing(run.report)]
        balanced = [run.assignment for run in observed if !isnothing(run.assignment)]
        expected = length(FACTORIAL_SEEDS)
        completed = length(observed)
        metric(field) = mean_or_nothing([run.report[field] for run in observed if !isnothing(run.report[field])])
        terminations = sort!(unique([run.report["termination"] for run in observed]))
        reasons = join(("$t=$(count(run -> run.report["termination"] == t, observed))" for t in terminations), ',')
        diversity = [pair_disagreement(balanced[i], balanced[j]) for i in eachindex(balanced) for j in 1:(i - 1)]
        tsv_row(io, (cell, expected, completed, expected - completed, length(balanced),
            iszero(completed) ? nothing : length(balanced) / completed,
            metric("time_to_export_balanced"), metric("best_regional_violation"), metric("time_to_first_balanced"),
            metric("tree_draws"), metric("backtracks"), metric("attempts"), isempty(reasons) ? nothing : reasons,
            length(unique(balanced)), mean_or_nothing(diversity)))
    end
end

function summarize_factorial(root, out)
    isdir(root) || throw(ArgumentError("run directory does not exist: $root"))
    ispath(out) && throw(ArgumentError("output path already exists: $out"))
    runs = [read_factorial_run(abspath(root), task) for task in 1:FACTORIAL_TASKS]
    hashes = Set(run.report["graph_sha256"] for run in runs if !isnothing(run.report))
    length(hashes) <= 1 || throw(ArgumentError("factorial reports contain different graph fingerprints"))
    parent = mkpath(dirname(abspath(out)))
    mktempdir(parent) do stage
        open(io -> write_factorial_runs(io, runs), joinpath(stage, "runs.tsv"), "w")
        open(io -> write_factorial_cells(io, runs), joinpath(stage, "cells.tsv"), "w")
        mv(stage, out)
    end
    return nothing
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    length(ARGS) == 2 || error("usage: summarize_factorial.jl RUN_DIRECTORY NEW_SUMMARY_DIRECTORY")
    summarize_factorial(ARGS...)
end
