include("ohio_house.jl")

const FACTORIAL_SEEDS = 21:28
const FACTORIAL_SETTINGS = (method=:hierarchical_polyacut, alpha=1.0, omega=1.0)
const FACTORIAL_FIXED = (region_mode=:soft, temperature=1.0, max_backtracks_per_attempt=400)
const ORIGINAL_BUDGET = (max_restarts=19, max_backtracks=8_000, max_tree_draws=70_000, max_seconds=120)
const EXPANDED_BUDGET = (max_restarts=59, max_backtracks=24_000, max_tree_draws=210_000, max_seconds=240)
const FACTORIAL_CELLS = (
    A=(; ORIGINAL_BUDGET..., target_regional_violation=nothing),
    B=(; ORIGINAL_BUDGET..., target_regional_violation=20),
    C=(; EXPANDED_BUDGET..., target_regional_violation=nothing),
    D=(; EXPANDED_BUDGET..., target_regional_violation=20),
)
const FACTORIAL_TASKS = length(FACTORIAL_CELLS) * length(FACTORIAL_SEEDS)

function factorial_task(task)
    1 <= task <= FACTORIAL_TASKS || throw(ArgumentError("task must be in 1:$FACTORIAL_TASKS"))
    seed_index, cell_index = divrem(task - 1, length(FACTORIAL_CELLS))
    cell = keys(FACTORIAL_CELLS)[cell_index + 1]
    seed = UInt64(FACTORIAL_SEEDS[seed_index + 1])
    options = merge(FACTORIAL_FIXED, FACTORIAL_CELLS[cell])
    return (; cell, seed, options)
end

function ohio_factorial_main(args=ARGS)
    if args == ["--matrix-size"]
        println(FACTORIAL_TASKS)
        return
    end
    options = cli_args(args, ("--graph", "--out", "--task"))
    task = factorial_task(parse(Int, required_arg(options, "--task")))
    settings = FACTORIAL_SETTINGS
    config = method_config(settings.method; alpha=settings.alpha, task.options...)
    return run_ohio_benchmark(required_arg(options, "--graph"), required_arg(options, "--out"),
                              settings, task.seed, config)
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    ohio_factorial_main()
end
