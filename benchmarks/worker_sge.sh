#!/usr/bin/env bash
set -euo pipefail

mode=$1
repo=$2
out=$3
julia_bin=$4
cd "$repo"
julia=("$julia_bin" --project="$repo/benchmarks" --startup-file=no --threads=1)
case "$mode" in
    setup)
        "${julia[@]}" benchmarks/setup_grid.jl
        rows=$("${julia[@]}" benchmarks/ohio_house.jl --matrix-size)
        [[ $rows == "$5" ]] || { echo "Unexpected matrix size: $rows" >&2; exit 2; }
        touch "$out/setup.ok"
        ;;
    run)
        [[ -f $out/setup.ok ]] || { echo "PolyaCut dependency setup failed" >&2; exit 2; }
        : "${SGE_TASK_ID:?Run benchmarks through an SGE array}"
        graph=$5
        seed=$6
        seconds=$7
        shift 7
        exec "${julia[@]}" benchmarks/ohio_house.jl --graph "$graph" --out "$out/task-$SGE_TASK_ID" \
            --task "$SGE_TASK_ID" --seed "$seed" --max-seconds "$seconds" "$@"
        ;;
    factorial_setup)
        : "${JOB_ID:?Run setup and tests through SGE}"
        "${julia[@]}" benchmarks/setup_grid.jl --test
        tasks=$("${julia[@]}" benchmarks/ohio_factorial.jl --matrix-size)
        [[ $tasks == "$5" ]] || { echo "Unexpected factorial size: $tasks" >&2; exit 2; }
        touch "$out/setup.ok"
        ;;
    factorial)
        [[ -f $out/setup.ok ]] || { echo "PolyaCut setup or regression tests failed" >&2; exit 2; }
        : "${SGE_TASK_ID:?Run benchmarks through an SGE array}"
        exec "${julia[@]}" benchmarks/ohio_factorial.jl --graph "$5" \
            --out "$out/task-$SGE_TASK_ID" --task "$SGE_TASK_ID"
        ;;
    factorial_summary)
        [[ -f $out/setup.ok ]] || { echo "PolyaCut setup or regression tests failed" >&2; exit 2; }
        : "${JOB_ID:?Run factorial summarization through SGE}"
        exec "${julia[@]}" benchmarks/summarize_factorial.jl "$out" "$out/summary"
        ;;
    repair)
        project=$5
        shift 5
        exec "$julia_bin" --project="$project" --startup-file=no --threads=1 \
            benchmarks/anneal_ohio_seed.jl --out "$out" "$@"
        ;;
    *)
        echo "Unexpected worker mode: $mode" >&2
        exit 2
        ;;
esac
