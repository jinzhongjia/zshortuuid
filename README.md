# zshortuuid

A high-performance Zig 0.17.0 / 0.17.1 port of [`lithammer/shortuuid`](https://github.com/lithammer/shortuuid).

The default alphabet is:

```text
23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz
```

The 16 UUID bytes are interpreted as a big-endian 128-bit integer and encoded into base57 with the most significant digit first. Default output is always 22 characters, and the default encoding and decoding hot paths perform no heap allocations.

## Compatibility

- `New` / UUIDv4: cryptographically secure randomness with 122 random bits.
- UUIDv7: 60-bit monotonic timestamp matching Go's `uuid.NewV7`, strictly ordered within the same millisecond.
- UUIDv5: `SHA-1(namespace || name)`, supporting DNS, URL, OID, and X.500 namespaces.
- Default base57 fast path.
- Custom alphabets: sorted and deduplicated by Unicode code point, supporting both ASCII and multibyte UTF-8.
- Decode errors: invalid characters and 128-bit overflow.
- Short input decoding: missing high-order digits are zero-padded; `decode` does not validate shortuuid length or version.
- UUID text parsing and formatting.

## Usage

```zig
const std = @import("std");
const shortuuid = @import("zshortuuid");

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // Returns [22]u8 without heap allocation.
    var id = try shortuuid.newV7(io);
    std.debug.print("{s}\n", .{&id});

    // Decodes to 16 network-byte-order bytes per RFC 9562.
    const uuid = try shortuuid.decode(&id);
    _ = try shortuuid.encode(uuid, &id);
}
```

Explicit version selection:

```zig
const random_v4 = try shortuuid.newV4(io);
const ordered_v7 = try shortuuid.newV7(io);
const named_v5 = shortuuid.newV5(shortuuid.name_space_dns, "example.com");
const raw_v5 = shortuuid.uuidV5(shortuuid.name_space_dns, "example.com");
```

`newWithNamespace` (matching upstream `NewWithNamespace`) uses the URL namespace for `http://` / `https://` prefixes (case-insensitive) and the DNS namespace for other names; an empty name still generates a random UUIDv4:

```zig
const id = try shortuuid.newWithNamespace(io, "example.com");
```

## Custom Alphabets

```zig
const allocator = init.arena.allocator();
var encoder = try shortuuid.Encoder.init(allocator, "0123456789abcdef");
defer encoder.deinit(allocator);

var buffer: [32]u8 = undefined;
const encoded = try encoder.encode(raw_v5, &buffer);
// cfbff0d193755685968c48ce8b15ae17

const decoded = try encoder.decode(encoded);
```

The encoder sorts and deduplicates the alphabet, so input character order does not affect output. At least two distinct characters are required. For multibyte alphabets, size output buffers with `encoder.encodedCapacity()`:

```zig
var encoder = try shortuuid.Encoder.init(allocator, "うえおなにぬねのウエオナニヌネノ");
defer encoder.deinit(allocator);

const encoded = try encoder.encodeAlloc(raw_v5, allocator);
defer allocator.free(encoded);
```

To prepare an alphabet on each call:

```zig
const encoded = try shortuuid.newWithAlphabet(io, allocator, "0123456789abcdef");
defer allocator.free(encoded);
```

For custom encoding schemes, implement `encode` / `decode` and wrap the value with `EncoderInterface.from(&value)`:

```zig
const interface = shortuuid.EncoderInterface.from(&my_encoder);
const encoded = try shortuuid.newWithEncoder(io, interface, &buffer);
```

## Decoding and Validation

`decode` accepts empty and short inputs and pads missing high-order digits with zeros on the left. As a result, it is not a shortuuid validity check:

```zig
const valid_len = encoded.len == 22; // default base57
```

Invalid characters return `error.InvalidCharacter`, values exceeding 128 bits return `error.OutOfRange`, and undersized output buffers return `error.OutputTooSmall`.

## Performance Design

- Default encoding: fixed 22-byte caller-owned buffer, `10 + 10 + 2` digit-group conversion, and compile-time constant base57 division.
- Default decoding: accumulates 10-digit groups into `u64`, then folds into 128 bits with overflow checking.
- x86_64: 128/64 division uses two hardware `divq` instructions equivalent to Go's `math/bits.Div64`, avoiding Zig's generic `__udivti3` call; other architectures use a portable fallback.
- ASCII custom alphabets: 256-byte reverse lookup table.
- Multibyte custom alphabets: pre-encoded UTF-8 bytes, direct table lookup for compact code-point ranges, and binary search for wider ranges.
- UUIDv7: the mutex guards only the monotonic timestamp state; secure random bytes are read outside the lock.

## Building and Testing

```sh
zig build test -Doptimize=ReleaseSafe
zig build test -Doptimize=ReleaseFast
zig build bench -Doptimize=ReleaseFast
```

Tests reuse upstream Go test vectors and behavior directly:

- `tests/go_vectors.zig`: 116 default encode/decode vectors.
- `tests/go_goldens.zig`: UUIDv5 and custom/Unicode alphabet golden values.
- Independent 256-bit test oracle: covers group flushes, partial trailing groups, leading zeros, and overflow.
- Exact encoded lengths: covers bases 2 through 4096.
- UUIDv4/v7 version bits, variant bits, timestamps, and strict ordering across 1000 generations.
- Allocation failures and memory leaks checked with `std.testing.allocator`.

Vector source: `lithammer/shortuuid` `master`, commit `5cb5511e44174959c8bb18d13b67ef8cca52adb1`.

## License

MIT. Original copyright by Peter Lithammer; see `LICENSE` for details.
