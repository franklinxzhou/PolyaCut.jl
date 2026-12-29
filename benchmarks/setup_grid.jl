using Pkg

ARGS in (String[], ["--test"]) || error("usage: setup_grid.jl [--test]")
Pkg.instantiate()
if ARGS == ["--test"]
    Pkg.activate(joinpath(@__DIR__, ".."))
    Pkg.instantiate()
    Pkg.test()
    Pkg.activate(@__DIR__)
    include("test_adapter.jl")
end
