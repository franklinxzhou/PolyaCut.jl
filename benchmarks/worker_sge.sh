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
        "${julia[@]}" -e 'using Pkg; Pkg.instantiate()'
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
