# Dev tasks (plain tools: nvim + luarocks busted + nlua + luacheck + stylua)

# Run all tests (each spec file in its own busted process for isolation)
test:
    rc=0; for f in $(find tests/himalaya -name "*_spec.lua" | sort); do busted "$f" || rc=1; done; exit $$rc

# Check formatting
fmt *args:
    stylua --check lua tests {{ args }}

# Format in place
fmt-fix:
    stylua lua tests

# Lint
lint:
    luacheck lua/ tests/
