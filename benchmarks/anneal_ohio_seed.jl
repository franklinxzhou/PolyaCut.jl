using SHA

function ohio_anneal_options(args)
    allowed = ("--bud-root", "--graph-root", "--candidate", "--resume-from", "--out", "--seed",
               "--steps", "--cycles", "--county-scale", "--log-every")
    iseven(length(args)) || throw(ArgumentError("pass a value for every option"))
    options = Dict{String,String}()
    for i in 1:2:length(args)
        flag = args[i]
        flag in allowed && !haskey(options, flag) ||
            throw(ArgumentError("unknown or duplicate option: $flag"))
        options[flag] = args[i + 1]
    end
    for flag in ("--bud-root", "--out", "--seed")
        haskey(options, flag) || throw(ArgumentError("$flag is required"))
    end
    haskey(options, "--candidate") != haskey(options, "--resume-from") ||
        throw(ArgumentError("provide exactly one of --candidate and --resume-from"))
    bud_root = abspath(options["--bud-root"])
    root = get(options, "--graph-root", joinpath(bud_root, "data", "graph", "house_v1"))
    seed = parse(UInt64, options["--seed"])
    steps = parse(Int, get(options, "--steps", "1000000"))
    cycles = parse(Int, get(options, "--cycles", "2"))
    log_every = parse(Int, get(options, "--log-every", "5000"))
    county_scale = parse(Float64, get(options, "--county-scale", "20"))
    0 < cycles <= steps && log_every > 0 || throw(ArgumentError("invalid annealing step or log settings"))
    isfinite(county_scale) && county_scale >= 1 || throw(ArgumentError("county scale must be finite and ≥ 1"))
    candidate = haskey(options, "--candidate") ? abspath(options["--candidate"]) : nothing
    resume_from = haskey(options, "--resume-from") ? abspath(options["--resume-from"]) : nothing
    return (; bud_root, root, candidate, resume_from, out=abspath(options["--out"]),
            seed, steps, cycles, log_every, county_scale)
end

function require_polya_provenance(metadata, graph_hash)
    provenance = metadata["provenance"]
    provenance["initializer"] == "PolyaCut" && provenance["used_enacted_assignment"] === false ||
        throw(ArgumentError("expected randomized PolyaCut provenance"))
    metadata["region"] == "residual" && metadata["graph_sha256"] == graph_hash ||
        throw(ArgumentError("PolyaCut result belongs to a different graph"))
    return nothing
end

function load_polya_seed(dir, graph_hash, ids, districts, bounds)
    metadata = CycleWalk.JSON.parsefile(joinpath(dir, "result.json"))
    require_polya_provenance(metadata, graph_hash)
    metadata["status"] in ("balanced", "feasible") && metadata["validation"]["balanced"] === true ||
        throw(ArgumentError("expected a complete population-balanced PolyaCut result"))
    metadata["districts"] == districts && metadata["population_bounds"] == collect(bounds) ||
        throw(ArgumentError("PolyaCut and BUD district counts or population bounds differ"))

    bytes = read(joinpath(dir, "assignment.json"))
    assignment_sha256 = bytes2hex(sha256(bytes))
    assignment = CycleWalk.JSON.parse(String(bytes))
    assignment isa AbstractDict && Set(keys(assignment)) == Set(ids) ||
        throw(ArgumentError("PolyaCut assignment IDs must match the BUD quotient IDs exactly"))
    labels = map(ids) do id
        d = assignment[id]
        d isa Integer && !(d isa Bool) && 1 <= d <= districts ||
            throw(ArgumentError("invalid PolyaCut district at quotient ID $id"))
        Int(d)
    end
    return (; metadata, labels, assignment_sha256)
end

function audit_balanced_seed(base, labels, hc)
    audit = house_hard_audit(base, labels, hc)
    all(isempty, (audit.bad_pop, audit.missing, audit.disconnected)) ||
        throw(ArgumentError("assignment failed the independent BUD population or connectivity audit"))
    return audit
end

function audit_polya_seed(base, labels, hc, metadata)
    audit = audit_balanced_seed(base, labels, hc)
    validation = metadata["validation"]
    audit.populations == validation["district_populations"] ||
        throw(ArgumentError("PolyaCut reported different district populations"))
    counts = validation["county_counts"]
    Set(keys(counts)) == Set(row.county for row in audit.county_rows) ||
        throw(ArgumentError("PolyaCut and BUD audited different county sets"))
    for row in audit.county_rows
        c = counts[row.county]
        (c["internal"], c["crossing"], c["touching"]) == (row.internal, row.crossing, row.touches) ||
            throw(ArgumentError("PolyaCut reported different county incidence for $(row.county)"))
    end
    audit.ok == validation["region_feasible"] ||
        throw(ArgumentError("PolyaCut and BUD disagree on county feasibility"))
    return audit
end

function load_bud_checkpoint(dir, graph_hash, ids, districts)
    metadata = CycleWalk.JSON.parsefile(joinpath(dir, "status.json"))
    require_polya_provenance(metadata, graph_hash)
    metadata["source"] == "PolyaCut" && metadata["status"] == "EXHAUSTED" &&
        isfile(joinpath(dir, "EXHAUSTED")) ||
        throw(ArgumentError("expected a finalized exhausted PolyaCut BUD repair"))

    bytes = read(joinpath(dir, "best_candidate.tsv"))
    assignment_sha256 = bytes2hex(sha256(bytes))
    get(metadata, "best_assignment_sha256", assignment_sha256) == assignment_sha256 ||
        throw(ArgumentError("best assignment does not match the checkpoint fingerprint"))
    io = IOBuffer(bytes)
    readline(io) == "quotient_id\tdistrict" || throw(ArgumentError("invalid BUD checkpoint header"))
    positions = Dict(id => i for (i, id) in enumerate(ids))
    labels = zeros(Int, length(ids))
    for row in eachline(io)
        fields = split(row, '\t')
        length(fields) == 2 || throw(ArgumentError("invalid BUD checkpoint row: $row"))
        id, district = fields
        i = get(positions, id, 0)
        i != 0 && labels[i] == 0 || throw(ArgumentError("unknown or duplicate quotient ID $id"))
        d = tryparse(Int, district)
        !isnothing(d) && 1 <= d <= districts ||
            throw(ArgumentError("invalid BUD district at quotient ID $id"))
        labels[i] = d
    end
    all(>(0), labels) || throw(ArgumentError("BUD checkpoint is missing quotient IDs"))
    return (; metadata, labels, assignment_sha256)
end

function repair_input(options, graph_hash, ids, base, hc)
    if isnothing(options.resume_from)
        input = load_polya_seed(options.candidate, graph_hash, ids, hc.num_dists, (hc.lo, hc.hi))
        audit_polya_seed(base, input.labels, hc, input.metadata)
        metadata = Dict{String,Any}(
            "provenance" => input.metadata["provenance"],
            "polyacut_run" => options.candidate,
            "polyacut_seed" => input.metadata["seed"],
            "polyacut_config" => input.metadata["configuration"],
            "polyacut_best_regional_violation" => input.metadata["best_regional_violation"],
            "polyacut_construction_seconds" => input.metadata["construction_seconds_including_graph_load"],
            "repair_stage" => 1,
            "previous_bud_seconds" => 0.0,
            "previous_steps_attempted" => 0,
        )
        return (; input.labels, input.assignment_sha256, metadata, expected_score=nothing)
    end

    input = load_bud_checkpoint(options.resume_from, graph_hash, ids, hc.num_dists)
    audit_balanced_seed(base, input.labels, hc)
    parent = input.metadata
    metadata = Dict{String,Any}(key => parent[key] for key in (
        "provenance", "polyacut_run", "polyacut_seed", "polyacut_config",
        "polyacut_best_regional_violation", "polyacut_construction_seconds",
    ))
    metadata["resumed_from"] = options.resume_from
    metadata["resumed_from_best_step"] = parent["best_step"]
    metadata["repair_stage"] = get(parent, "repair_stage", 1) + 1
    metadata["previous_bud_seconds"] = get(parent, "cumulative_bud_seconds", parent["bud_total_seconds"])
    metadata["previous_steps_attempted"] = get(parent, "cumulative_steps_attempted", parent["steps_attempted"])
    return (; input.labels, input.assignment_sha256, metadata, expected_score=parent["best_score"])
end

function random_forest_from_labels(graph, ids, assignment, rng)
    labels = Dict{Tuple{Vararg{String}},Int}((id,) => d for (id, d) in zip(ids, assignment))
    partition = LinkCutPartition(MultiLevelPartition(graph, labels), rng)
    CycleWalk.relabel_districts!(partition, labels)
    partition.node_to_dist == assignment ||
        error("CycleWalk changed the supplied quotient-ID assignment during forest construction")
    return partition
end

function bud_score_fields(score)
    return Dict("hard_total" => score.h, "packing" => score.pack, "crossing" => score.cross,
                "touching" => score.small, "single" => score.single, "soft_energy" => score.g)
end

function bud_violating_counties(audit)
    return Dict("packing" => audit.bad_pack, "crossing" => audit.bad_cross,
                "touching" => audit.bad_small, "single" => audit.bad_single)
end

function repair_polya_seed!(partition, base, hc, ids, rng, options, metadata, expected_score, repair_start)
    workspace = HouseInitWorkspace(base, hc)
    current = house_init_score!(workspace, partition.node_to_dist)
    initial_audit = house_init_verify_score(base, partition.node_to_dist, hc, current)
    metadata["initial_score"] = bud_score_fields(current)
    metadata["initial_violating_counties"] = bud_violating_counties(initial_audit)
    if isnothing(expected_score)
        current.h == metadata["polyacut_best_regional_violation"] ||
            error("PolyaCut and BUD report different initial violation totals")
    else
        metadata["initial_score"] == expected_score ||
            error("BUD checkpoint assignment does not match the previous best score")
    end
    metadata["status"] = "ANNEALING"
    write_json(joinpath(options.out, "status.json"), metadata)

    best = current
    best_labels = copy(partition.node_to_dist)
    best_step = attempted = positive = accepted = changes = 0
    repair_anneal_start = time_ns()
    bud = CycleWalk.build_bud_walk(population_only(hc); wilson_prob=0.0, updown_steps=0)
    best_path = joinpath(options.out, "best_candidate.tsv")
    open(joinpath(options.out, "trace.tsv"), "w") do io
        println(io, "step\tH\tpacking\tcrossing\ttouching\tG\tbest_H\tbest_G\tbest_step\tassignment_changes\telapsed_seconds")
        function record(step)
            house_init_verify_score(base, partition.node_to_dist, hc, current)
            fields = (step, current.h, current.pack, current.cross, current.small, current.g,
                      best.h, best.g, best_step, changes, (time_ns() - repair_anneal_start) / 1e9)
            println(io, join(fields, '\t'))
            flush(io)
            println("BUD step ", step, ", H=", current.h, ", best H=", best.h,
                    ", assignment changes=", changes)
            flush(stdout)
        end
        record(0)
        save_assignment(best_path, ids, best_labels)
        for step in 1:options.steps
            current.h == 0 && break
            parameters = house_anneal_parameters(step, options.steps, options.cycles)
            current, was_positive, was_accepted, changed =
                anneal_step!(partition, bud, rng, workspace, current, parameters)
            attempted = step
            positive += was_positive
            accepted += was_accepted
            changes += changed
            if isless(house_init_order(current), house_init_order(best))
                best = current
                best_labels .= partition.node_to_dist
                best_step = step
            end
            if step % options.log_every == 0 || step == options.steps || current.h == 0
                record(step)
                save_assignment(best_path, ids, best_labels)
            end
        end
    end
    metadata["anneal_seconds"] = (time_ns() - repair_anneal_start) / 1e9
    metadata["best_score"] = bud_score_fields(best)
    metadata["best_step"] = best_step
    metadata["best_assignment_sha256"] = open(io -> bytes2hex(sha256(io)), best_path)
    metadata["steps_attempted"] = attempted
    metadata["cumulative_steps_attempted"] = metadata["previous_steps_attempted"] + attempted
    metadata["positive_ratio_updates"] = positive
    metadata["accepted_updates"] = accepted
    metadata["accepted_assignment_changes"] = changes

    final_audit = house_init_verify_score(base, partition.node_to_dist, hc, current)
    best_audit = best_step == attempted ? final_audit : house_init_verify_score(base, best_labels, hc, best)
    metadata["best_violating_counties"] = bud_violating_counties(best_audit)
    feasible = current.h == 0
    if feasible
        final_audit.ok || error("BUD energy reached zero but the independent hard audit rejected it")
        require_house_feasible!(partition, hc)
        save_assignment(joinpath(options.out, "seed.tsv"), ids, partition.node_to_dist)
        write_json(joinpath(options.out, "seed.json"), Dict(id => d for (id, d) in zip(ids, partition.node_to_dist)))
    end
    total_seconds = (time_ns() - repair_start) / 1e9
    metadata["bud_total_seconds"] = total_seconds
    metadata["cumulative_bud_seconds"] = metadata["previous_bud_seconds"] + total_seconds
    metadata["certified_initialization_seconds"] = feasible ?
        metadata["polyacut_construction_seconds"] + metadata["cumulative_bud_seconds"] : nothing
    metadata["status"] = feasible ? "FEASIBLE" : "EXHAUSTED"
    write_json(joinpath(options.out, "status.json"), metadata)
    touch(joinpath(options.out, feasible ? "COMPLETE" : "EXHAUSTED"))
    println(metadata["status"], " after ", attempted, " BUD steps; best H=", best.h)
    return metadata
end

function run_polya_repair(options)
    pkgversion(CycleWalk) == v"0.2.4" || error("use the Ohio BUD environment with CycleWalk 0.2.4")
    ispath(options.out) && throw(ArgumentError("output path already exists: $(options.out)"))
    repair_start = time_ns()
    loaded = build_oh_house_graph(options.root, "residual"; county_scale=options.county_scale)
    hc = build_house_constraints(loaded)
    base = loaded.graph.graphs_by_level[end]
    ids = [String(a[loaded.fields.identity_field]) for a in base.node_attributes]
    input = repair_input(options, loaded.graph_sha256, ids, base, hc)
    rng = PCG.PCGStateOneseq(UInt64, options.seed)
    forest_start = time_ns()
    partition = random_forest_from_labels(loaded.graph, ids, input.labels, rng)
    forest_seconds = (time_ns() - forest_start) / 1e9
    mkpath(dirname(options.out))
    mkdir(options.out)
    metadata = merge!(input.metadata, Dict{String,Any}(
        "region" => "residual",
        "source" => "PolyaCut",
        "input_assignment_sha256" => input.assignment_sha256,
        "graph_sha256" => loaded.graph_sha256,
        "seed" => string(options.seed),
        "julia_version" => string(VERSION),
        "cyclewalk_version" => string(pkgversion(CycleWalk)),
        "steps_budget" => options.steps,
        "cycles" => options.cycles,
        "county_scale" => options.county_scale,
        "forest_construction_seconds" => forest_seconds,
    ))
    return repair_polya_seed!(partition, base, hc, ids, rng, options, metadata, input.expected_score, repair_start)
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    if ARGS == ["--help"]
        println("""
        julia --project=PINNED_BUD_PROJECT benchmarks/anneal_ohio_seed.jl
            --bud-root BUD_CHECKOUT (--candidate POLYACUT_RESULT_DIR | --resume-from BUD_REPAIR_DIR)
            --out NEW_DIR --seed N
            [--graph-root HOUSE_V1_DIR] [--steps N] [--cycles N] [--county-scale N] [--log-every N]
        """)
    else
        options = ohio_anneal_options(ARGS)
        include(joinpath(options.bud_root, "scripts", "initialization", "anneal_house_seed.jl"))
        run_polya_repair(options)
    end
end
