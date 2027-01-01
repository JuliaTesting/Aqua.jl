using Aqua, Test
using Base: PkgId
using UUIDs: uuid4

@testset "cold package initializers" begin
    for persistent in (false, true)
        mktempdir() do dir
            name = "ColdInitializer"
            uuid = uuid4()
            write(
                joinpath(dir, "Project.toml"),
                "name = $(repr(name))\nuuid = $(repr(string(uuid)))\n",
            )
            mkdir(joinpath(dir, "src"))
            timer = persistent ? "task[] = Timer(0.1; interval = 1)" : ""
            write(
                joinpath(dir, "src", "$name.jl"),
                """
module $name
const task = Ref{Timer}()

function __init__()
    touch(joinpath(dirname(@__DIR__), "initialized"))
    $timer
    return nothing
end
end
""",
            )
            pushfirst!(LOAD_PATH, dir)
            try
                result =
                    Aqua.has_persistent_tasks(PkgId(uuid, name); tmax = persistent ? 2 : 30)
                @test isfile(joinpath(dir, "initialized"))
                @test result == persistent
            finally
                popfirst!(LOAD_PATH)
            end
        end
    end
end
