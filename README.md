# lualua

A Lua interpreter, written in Lua. ("Lua で Lua を実装" — implement Lua in
Lua.)

`lualua` is a tree-walking interpreter: a lexer and recursive-descent
parser turn Lua source into an AST, and an evaluator walks that AST
directly, implementing the language's semantics — lexical scoping and
closures, control flow (including `goto`/labels), metatables, multiple
return values and varargs, coroutines, and error propagation (`pcall`
included) — in plain Lua.

## Design

Lua values are represented directly as host Lua values: `nil`, booleans,
numbers and strings map 1:1, a Lua table *is* a host table, and a Lua
closure *is* a host function (built dynamically from the AST + captured
environment). This means:

- Number arithmetic, raw table storage, string bytes, and pattern
  matching are handled by the host Lua runtime — the same way real Lua's C
  implementation leans on the C standard library and its own VM primitives.
  `lualua` itself supplies the *language*: parsing, scope/closure
  resolution, operator dispatch with metatable-aware coercion, control
  flow, and error semantics.
- `pcall`/`xpcall` are close to free: since a lualua call is an ordinary
  host function call, the host's own `pcall` correctly unwinds exactly the
  calls made by the interpreted program.
- `coroutine.*` delegates to the host's real stackful coroutines, so
  `coroutine.yield` inside interpreted Lua code performs a genuine yield.

This mirrors how most "language X hosted in language X" projects are
built in practice: the host's runtime does primitive data work, and the
project's own code is the part that actually implements the guest
language's semantics.

## What's implemented

- Full expression/statement grammar: `if`/`while`/`repeat`/numeric and
  generic `for`/`break`/`goto`+labels/`do` blocks, multiple
  assignment, local variables (incl. a fresh binding per loop iteration,
  matching Lua 5.4+ semantics).
- Functions: closures, varargs (`...`), multiple return values, method
  call sugar (`obj:m(...)`), recursive `local function`.
- Tables and the full metatable protocol: `__index`, `__newindex`,
  `__call`, `__tostring`, `__eq`, `__lt`, `__le`, `__len`, `__concat`,
  arithmetic/bitwise metamethods, `__pairs`.
- Operators with Lua's coercion rules (string↔number in arithmetic,
  integer/float subtype rules courtesy of the host), bitwise operators,
  floor division.
- Error handling: `error`/`assert`/`pcall`/`xpcall` with `file:line:`
  position prefixes matching reference Lua's formatting, and non-string
  error values (`error({...})`) passed through untouched.
- Coroutines (`coroutine.create`/`resume`/`yield`/`wrap`/`status`/...).
- Standard library: `base` (`print`, `type`, `tostring`, `tonumber`,
  `pairs`/`ipairs`/`next`, `setmetatable`/`getmetatable`, `rawget`/
  `rawset`/`rawequal`/`rawlen`, `select`, `unpack`, a minimal `require`),
  `string` (incl. pattern matching: `find`/`match`/`gmatch`/`gsub`),
  `table` (`insert`/`remove`/`concat`/`sort`/`pack`/`unpack`), `math`,
  minimal `os`/`io`.

## What's not (known limitations)

- `<close>` variable attributes are parsed but `__close` is never invoked.
- `goto` does not enforce Lua's static "can't jump into the scope of a
  local" restriction — it's more permissive than reference Lua.
- No `_ENV` upvalue semantics — globals are a single implicit table.
- Because each level of *interpreted* recursion costs several *host* Lua
  calls (walking the AST), deep interpreted recursion consumes host stack
  proportionally faster than native recursion. Several thousand levels of
  interpreted recursion work fine; beyond that you'll hit a `stack
  overflow` error (catchable via `pcall`, not a crash) sooner than
  reference Lua would. This is an inherent tree-walking-interpreter
  trade-off, not a bug.
- No `string.pack`/`utf8`/`debug` libraries.

## Usage

```
lua main.lua script.lua [args...]
```

## Tests

`tests/cases/*.lua` are ordinary Lua scripts. `tests/run.sh` runs each one
through both `lualua` and the host `lua`, and diffs the output — the host
interpreter doubles as the correctness oracle, so there are no
hand-maintained expected-output fixtures to keep in sync.

```
bash tests/run.sh
```

## Layout

```
src/lexer.lua        tokenizer
src/parser.lua        recursive-descent parser -> AST
src/interpreter.lua    tree-walking evaluator (scope, control flow, operators, metatables, errors)
src/stdlib.lua         standard library, installed into the interpreter's global table
main.lua               CLI entry point
tests/                 test scripts + runner
```
