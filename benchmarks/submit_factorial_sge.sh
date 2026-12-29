#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage: $0 {GRAPH_JSON|--test-only} NEW_RUN_DIRECTORY [--submit]" >&2
    exit 2
}

[[ $# == 2 || ( $# == 3 && $3 == --submit ) ]] || usage
repo=$(cd "$(dirname "$0")/.." && pwd)
graph=$1
out=$2
submit=${3:-}
[[ $out = /* ]] || out="$PWD/$out"
julia_bin=${POLYACUT_JULIA:-"$HOME/software/julia-1.12.6/bin/julia"}
concurrency=${POLYACUT_CONCURRENCY:-4}
tasks=32
task_range=${POLYACUT_TASK_RANGE:-1-$tasks}
[[ $concurrency =~ ^[1-9][0-9]*$ ]] || usage
if [[ $task_range =~ ^([1-9][0-9]*)-([1-9][0-9]*)$ ]]; then
    (( BASH_REMATCH[1] <= BASH_REMATCH[2] && BASH_REMATCH[2] <= tasks )) || usage
else
    usage
fi
if [[ $graph != --test-only && $graph != /* ]]; then
    graph="$PWD/$graph"
fi

if [[ $submit == --submit ]]; then
    if [[ $graph != --test-only && ! -r $graph ]]; then
        echo "Graph is unreadable: $graph" >&2
        exit 2
    fi
    julia_bin=$(command -v "$julia_bin")
    command -v qsub >/dev/null
    mkdir -p "$(dirname "$out")"
    mkdir "$out"
    mkdir "$out/logs"
fi

worker="$repo/benchmarks/worker_sge.sh"
common=(-terse -S /bin/bash -o "$out/logs" -e "$out/logs" -l h_vmem=4G)
setup=(-N polyacut_factorial_test -l h_rt=00:20:00 "$worker" factorial_setup "$repo" "$out" "$julia_bin" "$tasks")
array=(-N polyacut_factorial -l h_rt=00:10:00 -t "$task_range" -tc "$concurrency")
summary=(-N polyacut_factorial_summary -l h_rt=00:10:00)

if [[ $submit != --submit ]]; then
    printf '%q ' qsub "${common[@]}" "${setup[@]}"
    printf '\n'
    if [[ $graph != --test-only ]]; then
        printf '%q ' qsub "${common[@]}" "${array[@]}" -hold_jid TEST_JOB_ID "$worker" factorial "$repo" "$out" "$julia_bin" "$graph"
        printf '\n'
        printf '%q ' qsub "${common[@]}" "${summary[@]}" -hold_jid ARRAY_JOB_ID "$worker" factorial_summary "$repo" "$out" "$julia_bin"
        printf '\n'
    fi
    exit 0
fi

setup_id=$(qsub "${common[@]}" "${setup[@]}")
printf 'tests\t%s\n' "$setup_id" > "$out/jobs.tsv"
if [[ $graph != --test-only ]]; then
    array_id=$(qsub "${common[@]}" "${array[@]}" -hold_jid "${setup_id%%.*}" "$worker" factorial "$repo" "$out" "$julia_bin" "$graph")
    printf 'array\t%s\n' "$array_id" >> "$out/jobs.tsv"
    summary_id=$(qsub "${common[@]}" "${summary[@]}" -hold_jid "${array_id%%.*}" "$worker" factorial_summary "$repo" "$out" "$julia_bin")
    printf 'summary\t%s\n' "$summary_id" >> "$out/jobs.tsv"
fi
cat "$out/jobs.tsv"
