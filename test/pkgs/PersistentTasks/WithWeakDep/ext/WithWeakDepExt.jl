module WithWeakDepExt

using WithWeakDep, WeakDep

if haskey(ENV, "AQUA_TEST_EXTENSION_MARKER")
    touch(ENV["AQUA_TEST_EXTENSION_MARKER"])
end

end # module WithWeakDepExt
