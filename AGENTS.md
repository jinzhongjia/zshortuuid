# zshortuuid collaboration conventions

## Project

- `zshortuuid` is a Zig 0.17.0 / 0.17.1 port of `github.com/lithammer/shortuuid`.
- Wire compatibility with the Go implementation is the first priority.
- Performance is the second priority: optimize only after behavior is proven identical.
- The default base57 encoding and decoding hot paths must remain allocation-free.
- SHA-1 is used only for UUIDv5 compatibility, never as a general-purpose security hash.

## Git

- Do not add LLM co-author or generator attribution to commit messages.
- Keep commits focused by content; do not mix unrelated refactors, features, and fixtures.
- Do not commit build caches or generated binaries.
- When adding a top-level source, test, or tool directory, update `build.zig.zon` paths when it must be included in the package.

## Language and comments

- Keep code, comments, log and error text, `compileError` messages, build step descriptions, benchmark labels, and test names in English.
- Non-ASCII text is allowed when it is deliberate test data, such as UTF-8 alphabets and names.
- The user-facing `README.md` is Chinese; keep its API examples consistent with the code.
- Comments describe current behavior, constraints, and the reason for them. Do not add milestones, progress logs, historical results, or future plans.
- A regression test may include one sentence explaining the incorrect behavior it prevents.

## Logging and output

- Library code must not log on hot paths or during normal operation.
- Use `std.debug.print` only for test diagnostics and standalone tool output such as `tools/bench.zig`.
- Return errors instead of printing and continuing when an operation cannot be completed safely.

## Repository layout

- `src/shortuuid.zig`: public API, UUIDv4/v5/v7 generation, namespace helpers.
- `src/encoder.zig`: default base57 fast path, generic base-N encoding and decoding, encoder interface.
- `src/alphabet.zig`: alphabet normalization, exact encoded lengths, and lookup tables.
- `src/u128.zig`: allocation-free 128-bit arithmetic and the x86_64 division fast path.
- `src/uuid.zig`: UUID byte type, parsing, formatting, namespaces, and version helpers.
- `src/utf8.zig`: strict UTF-8 decoding and encoding used by custom alphabets.
- `tests/go_vectors.zig` and `tests/go_goldens.zig`: fixtures imported from the upstream Go tests.
- `tests/shortuuid_test.zig`: compatibility, boundary, reference-oracle, and allocation tests.
- `tools/bench.zig`: standalone allocation-free benchmarks.
- `README.md`: public usage, compatibility behavior, and current performance design.

## Compatibility rules

- Treat UUID bytes as a big-endian 128-bit integer and emit the most significant digit first.
- Keep the default alphabet sorted and deduplicated. Default output is always exactly 22 bytes.
- `decode` accepts empty and short input and zero-pads missing high-order digits. It is not a length or version validator.
- Unknown characters return `error.InvalidCharacter`; values above 128 bits return `error.OutOfRange`.
- Custom alphabets are sorted and deduplicated by Unicode code point. ASCII and multibyte alphabets must produce identical numeric mappings.
- Malformed UTF-8 in an alphabet is converted to U+FFFD, matching Go's `[]rune` behavior. Malformed UTF-8 during decoding is an invalid character.
- UUIDv5 hashes the raw namespace bytes followed by the raw name bytes. Do not normalize or case-fold names.
- UUIDv7 uses Go's 60-bit timestamp scheme, including the 12-bit sub-millisecond fraction and monotonic increment within a tick.
- UUIDv4 and UUIDv7 use `io.randomSecure`; never substitute `std.Random.DefaultPrng`.
- Preserve the existing error names and buffer contracts unless a breaking change is intentional and documented.

## Zig 0.17 requirements

- All changes must compile with both Zig 0.17.0 and 0.17.1.
- Accept `std.Io` for randomness and clocks; accept `std.mem.Allocator` for owned allocations.
- Use allocator-explicit `std.ArrayList` APIs and `std.Io.Mutex`; do not reintroduce removed `std.Thread.Mutex` or `std.crypto.random` APIs.
- Use explicit big-endian reads and writes for UUID and integer conversion.
- Check arithmetic overflow explicitly. Wrapping arithmetic is allowed only when the wrap is intentional and documented.
- Keep allocation ownership exact. Every owned alphabet, encoder, and allocated string must be released exactly once.
- Architecture-specific assembly must have a portable fallback and must compile for non-x86_64 targets.
- Do not allocate in `new`, `newV4`, `newV5`, `newV7`, default `encode`, or default `decode`.

## Tests and benchmarks

Run the full matrix before finishing a behavior or performance change:

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build test -Doptimize=ReleaseFast
zig build bench -Doptimize=ReleaseFast
```

Repeat the test matrix with both supported Zig toolchains.

Additional requirements:

- Keep all 116 upstream default vectors and all custom-alphabet golden values passing.
- When changing base-N logic, run the independent 256-bit encode and decode oracles.
- Keep exact encoded-length coverage for bases 2 through 4096.
- Test zero, maximum 128-bit values, low-word carries, overflow, short input, leading zero digits, and malformed UTF-8.
- Use `std.testing.allocator` and allocation-failure tests for owned objects.
- Benchmark default base57 first; do not add a hard-coded timing threshold without a stable reason.
- If a benchmark result is discussed in docs or a commit message, include the Zig version, optimization mode, and machine context.

## Documentation and completion

- Keep `README.md` limited to current public behavior, usage, and lasting design decisions.
- Do not add permanent development logs or progress documents; merge lasting conclusions into `README.md`.
- Before finishing: run `zig fmt --check build.zig build.zig.zon src tests tools`, run the test matrix, and check `git status` for generated artifacts.
