module TestPersistentTasks

include("preamble.jl")
using Base: PkgId, UUID
using Pkg: TOML

function getid(name, root = joinpath(@__DIR__, "pkgs", "PersistentTasks"))
    path = joinpath(root, name)
    if path ∉ LOAD_PATH
        pushfirst!(LOAD_PATH, path)
    end
    prj = TOML.parsefile(joinpath(path, "Project.toml"))
    return PkgId(UUID(prj["uuid"]), prj["name"])
end


@testset "PersistentTasks" begin
    @test !Aqua.has_persistent_tasks(getid("TransientTask"))

    result = Aqua.find_persistent_tasks_deps(getid("TransientTask"))
    @test result == []

    if Base.VERSION >= v"1.10-"
        println("### Expected output START ###")
        @test Aqua.has_persistent_tasks(getid("PersistentTask"); tmax = 2)

        result = Aqua.find_persistent_tasks_deps(getid("UsesBoth"); tmax = 2)
        println("### Expected output END ###")
        @test result == ["PersistentTask"]

        # `UsesTransientTask` depends on the unregistered `TransientTask`, which is
        # only reachable through the stacked `LOAD_PATH`; the check must respect
        # this environment.
        @test !Aqua.has_persistent_tasks(getid("UsesTransientTask"))
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "dependencies tracked by path in the manifest" begin
    if Base.VERSION >= v"1.10-"
        # `WithDevDep` depends on the unregistered `TransientTask`, which is only
        # reachable through the relative `path` entry in `WithDevDep/Manifest.toml`
        # (like a `dev`ed dependency). Only `WithDevDep` itself is put on the
        # `LOAD_PATH`.
        @test !Aqua.has_persistent_tasks(getid("WithDevDep"))
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "dependency only listed in the manifest (#408)" begin
    if Base.VERSION >= v"1.10-"
        # Registry metadata may supply dependencies absent from the installed
        # Project.toml. The wrapper must preserve the graph Julia actually loads.
        id = getid("WithManifestDep")
        pkgdir = joinpath(@__DIR__, "pkgs", "PersistentTasks", "WithManifestDep")
        entries = Aqua.manifest_entries(id, pkgdir)
        entry = only(entries["ManifestDep"])
        deps = get(entry, "deps", Dict{String,Any}())
        @test get(deps, "TransientTask", nothing) == "94ae9332-58b0-4342-989c-0a7e44abcca9"
        @test haskey(entries, "TransientTask")
        # Weak dependencies and extensions also come from the manifest.
        @test get(entry, "weakdeps", nothing) ==
              Dict("WeakDep" => "3cde2de9-ee7b-4b25-8690-5239480cd1b3")
        @test get(entry, "extensions", nothing) ==
              Dict("ManifestDepWeakDepExt" => "WeakDep")
        @test !haskey(entries, "WeakDep")
        @test !Aqua.has_persistent_tasks(id)
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "dependency without Project.toml (#404)" begin
    if Base.VERSION >= v"1.10-"
        # `RequireDep` ships only a `REQUIRE` file, like packages released before
        # Pkg 1.0; its name, UUID and dependencies come from the manifest.
        id = getid("WithRequireDep")
        pkgdir = joinpath(@__DIR__, "pkgs", "PersistentTasks", "WithRequireDep")
        entries = Aqua.manifest_entries(id, pkgdir)
        @test only(entries["RequireDep"])["deps"] ==
              Dict("TransientTask" => "94ae9332-58b0-4342-989c-0a7e44abcca9")
        @test haskey(entries, "TransientTask")
        @test !Aqua.has_persistent_tasks(id)
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "weak dependency duplicated in [deps]" begin
    # `WithWeakDep` lists `WeakDep` in both `[deps]` and `[weakdeps]`, the idiom
    # for supporting Julia < 1.9. Issue #399.
    getid("TransientTask")
    id = getid("WithWeakDep")
    pkgdir = joinpath(@__DIR__, "pkgs", "PersistentTasks", "WithWeakDep")

    # `WeakDep` is not installed: it must be skipped, not errored on, and the
    # manifest must not claim it as a dependency.
    entries = Aqua.manifest_entries(id, pkgdir)
    @test !haskey(entries, "WeakDep")
    entry = only(entries["WithWeakDep"])
    @test !haskey(entry["deps"], "WeakDep")
    @test haskey(entry["weakdeps"], "WeakDep")
    if Base.VERSION >= v"1.10-"
        @test !Aqua.has_persistent_tasks(id)
    end

    # Once installed, the weak dependency is traversed so the extension stays
    # loadable, but it still is not one of the entry's `deps`.
    getid("WeakDep")
    entries = Aqua.manifest_entries(id, pkgdir)
    @test haskey(entries, "WeakDep")
    @test !haskey(only(entries["WithWeakDep"])["deps"], "WeakDep")
    if Base.VERSION >= v"1.10-"
        @test !Aqua.has_persistent_tasks(id)
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "only precompile requested extensions (reachable = $reachable)" for reachable in
                                                                             (false, true)
    if Base.VERSION >= v"1.10-"
        getid("TransientTask")
        weakdep_uuid = string(getid("WeakDep").uuid)
        mktempdir(; prefix = "Aqua PersistentTasks ") do dir
            # Use a fresh source path so a cached extension cannot hide compilation.
            cp(
                joinpath(@__DIR__, "pkgs", "PersistentTasks", "WithWeakDep"),
                joinpath(dir, "WithWeakDep"),
            )
            if reachable
                # Make the trigger reachable through a dependency that never imports it.
                transient = cp(
                    joinpath(@__DIR__, "pkgs", "PersistentTasks", "TransientTask"),
                    joinpath(dir, "TransientTask"),
                )
                open(joinpath(transient, "Project.toml"), "a") do io
                    println(io, "\n[deps]\nWeakDep = ", repr(weakdep_uuid))
                end
                getid("TransientTask", dir)
            end
            id = getid("WithWeakDep", dir)
            marker = joinpath(dir, "extension-loaded")
            withenv("AQUA_TEST_EXTENSION_MARKER" => marker) do
                @test !Aqua.has_persistent_tasks(id)
                @test !isfile(marker)
                @test !Aqua.has_persistent_tasks(
                    id,
                    expr = quote
                        @assert @ccall(jl_generating_output()::Cint) == 1
                        Base.require(Base.PkgId(Base.UUID($weakdep_uuid), "WeakDep"))
                        extension = Base.get_extension(WithWeakDep, :WithWeakDepExt)
                        @assert extension !== nothing
                    end,
                )
            end
        end
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "cold initializers under restricted cache creation" begin
    if Base.VERSION >= v"1.10-"
        mode = Base.VERSION >= v"1.11-" ? "existing" : "no"
        project = dirname(Base.active_project())
        script = joinpath(@__DIR__, "cold_persistent_tasks.jl")
        cmd = `$(Base.julia_cmd()) --startup-file=no --compiled-modules=$mode --project=$project $script`
        load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
        @test success(pipeline(addenv(cmd, "JULIA_LOAD_PATH" => load_path); stdout, stderr))
    end
end

@testset "manifest_entries checks the package identity" begin
    pkgdir = joinpath(@__DIR__, "pkgs", "PersistentTasks", "TransientTask")
    wrong = PkgId(UUID("00000000-0000-0000-0000-000000000001"), "TransientTask")
    @test_throws ErrorException Aqua.manifest_entries(wrong, pkgdir)
end

@testset "precompilation failure is reported as an error" begin
    if Base.VERSION >= v"1.10-"
        # A package that fails to precompile must be reported as a
        # precompilation error rather than misclassified as a persistent task.
        @test_throws "precompilation error" Aqua.has_persistent_tasks(
            getid("FailsToPrecompile"),
        )
    end
    filter!(str -> !occursin("PersistentTasks", str), LOAD_PATH)
end

@testset "test_persistent_tasks(expr)" begin
    if Base.VERSION >= v"1.10-"
        @test !Aqua.has_persistent_tasks(
            getid("TransientTask"),
            expr = quote
                fetch(Threads.@spawn nothing)
            end,
        )
        @test Aqua.has_persistent_tasks(
            getid("TransientTask"),
            tmax = 2,
            expr = quote
                Threads.@spawn while true
                    sleep(0.5)
                end
            end,
        )
    end
end

end
