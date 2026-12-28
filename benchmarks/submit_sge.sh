#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage: $0 GRAPH_JSON RUN_DIRECTORY [--submit] [-- SEARCH_OPTIONS...]" >&2
    exit 2
}

[[ $# -ge 2 ]] || usage
repo=$(cd "$(dirname "$0")/.." && pwd)
graph=$1
out=$2
shift 2
submit=false
if [[ ${1:-} == --submit ]]; then
    submit=true
    shift
fi
if [[ $# -gt 0 ]]; then
    [[ $1 == -- ]] || usage
    shift
fi
(( $# % 2 == 0 )) || usage

[[ $graph = /* ]] || graph="$PWD/$graph"
[[ $out = /* ]] || out="$PWD/$out"
julia_bin=${POLYACUT_JULIA:-julia}
seed=${POLYACUT_FIRST_SEED:-1}
seeds=${POLYACUT_SEEDS:-3}
concurrency=${POLYACUT_CONCURRENCY:-4}
seconds=${POLYACUT_MAX_SECONDS:-120}
[[ $seed =~ ^[0-9]+$ && $seeds =~ ^[1-9][0-9]*$ && $concurrency =~ ^[1-9][0-9]*$ ]] ||
    { echo "Set a nonnegative first seed and positive seed count and concurrency." >&2; exit 2; }
[[ $seconds =~ ^[0-9]+([.][0-9]+)?$ ]] ||
    { echo "Set a finite nonnegative POLYACUT_MAX_SECONDS." >&2; exit 2; }

# The setup job checks this against the Julia matrix before the array can run.
rows=24
tasks=$((rows * seeds))
task_range=${POLYACUT_TASK_RANGE:-1-$tasks}
if [[ $task_range =~ ^([1-9][0-9]*)-([1-9][0-9]*)$ ]]; then
    first_task=${BASH_REMATCH[1]}
    last_task=${BASH_REMATCH[2]}
    (( first_task <= last_task && last_task <= tasks )) ||
        { echo "Task range must fit within 1-$tasks." >&2; exit 2; }
else
    echo "Use FIRST-LAST for POLYACUT_TASK_RANGE." >&2
    exit 2
fi
if [[ $submit == true ]]; then
    [[ -r $graph ]] || { echo "Graph is unreadable: $graph" >&2; exit 2; }
    julia_bin=$(command -v "$julia_bin")
    command -v qsub >/dev/null
    mkdir -p "$(dirname "$out")"
    mkdir "$out"
    mkdir "$out/logs"
fi

worker="$repo/benchmarks/worker_sge.sh"
common=(-terse -S /bin/bash -o "$out/logs" -e "$out/logs" -l h_vmem=2G)
setup=(-N polyacut_setup -l h_rt=00:20:00)
array=(-N polyacut_ohio -l "h_rt=${POLYACUT_JOB_WALLTIME:-00:20:00}" -t "$task_range" -tc "$concurrency")
if [[ $submit == false ]]; then
    printf 'Dry run for tasks %s\n' "$task_range"
    printf '%q ' qsub "${common[@]}" "${setup[@]}" "$worker" setup "$repo" "$out" "$julia_bin" "$rows"
    printf '\n'
    printf '%q ' qsub "${common[@]}" "${array[@]}" -hold_jid SETUP_ID "$worker" run "$repo" "$out" "$julia_bin" "$graph" "$seed" "$seconds" "$@"
    printf '\n'
    exit 0
fi

setup_id=$(qsub "${common[@]}" "${setup[@]}" "$worker" setup "$repo" "$out" "$julia_bin" "$rows")
printf 'setup\t%s\n' "$setup_id" > "$out/jobs.tsv"
run_id=$(qsub "${common[@]}" "${array[@]}" -hold_jid "${setup_id%%.*}" "$worker" run "$repo" "$out" "$julia_bin" "$graph" "$seed" "$seconds" "$@")
printf 'array\t%s\n' "$run_id" >> "$out/jobs.tsv"
cat "$out/jobs.tsv"
