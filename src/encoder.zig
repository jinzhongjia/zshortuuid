const std = @import("std");
const alphabet_mod = @import("alphabet.zig");
const uuid_mod = @import("uuid.zig");
const U128 = @import("u128.zig").U128;

const Alphabet = alphabet_mod.Alphabet;
const Uuid = uuid_mod.Uuid;
const default_alphabet = alphabet_mod.default_alphabet;

pub const EncodeError = error{OutputTooSmall};
pub const DecodeError = error{InvalidCharacter} || error{OutOfRange};

const b57_max_u64_divisor: u64 = 362033331456891249; // 57^10
const default_encoded_len = 22;

const default_reverse: [256]u8 = reverse: {
    var table: [256]u8 = @splat(alphabet_mod.invalid_index);
    for (default_alphabet, 0..) |byte, index| table[byte] = @intCast(index);
    break :reverse table;
};

/// Allocation-free base57 encoder. Encode writes into caller-owned storage;
/// the returned slice always has exactly 22 bytes.
pub const DefaultEncoder = struct {
    pub fn encode(self: DefaultEncoder, uuid: Uuid, output: []u8) EncodeError![]const u8 {
        _ = self;
        return encodeBase57(uuid, output);
    }

    pub fn encodeAlloc(self: DefaultEncoder, uuid: Uuid, allocator: std.mem.Allocator) ![]u8 {
        _ = self;
        const output = try allocator.alloc(u8, default_encoded_len);
        errdefer allocator.free(output);
        _ = try encodeBase57(uuid, output);
        return output;
    }

    pub fn decode(self: DefaultEncoder, input: []const u8) DecodeError!Uuid {
        _ = self;
        return decodeBase57(input);
    }

    pub fn encodedLen(self: DefaultEncoder) usize {
        _ = self;
        return default_encoded_len;
    }
};

pub const default_encoder = DefaultEncoder{};

/// An initialized custom encoder. The default alphabet uses the specialized
/// base57 path and owns no allocations; other alphabets own an Alphabet value.
pub const Encoder = union(enum) {
    default,
    alphabet: Alphabet,

    pub fn init(allocator: std.mem.Allocator, text: []const u8) alphabet_mod.AlphabetError!Encoder {
        var alphabet = try Alphabet.init(allocator, text);
        if (alphabet.isDefault()) {
            alphabet.deinit(allocator);
            return .default;
        }
        return .{ .alphabet = alphabet };
    }

    pub fn deinit(self: *Encoder, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .default => {},
            .alphabet => |*alphabet| alphabet.deinit(allocator),
        }
        self.* = undefined;
    }

    pub fn encode(self: *const Encoder, uuid: Uuid, output: []u8) EncodeError![]const u8 {
        switch (self.*) {
            .default => return encodeBase57(uuid, output),
            .alphabet => |*alphabet| return encodeAlphabet(alphabet, uuid, output),
        }
    }

    pub fn encodeAlloc(self: *const Encoder, uuid: Uuid, allocator: std.mem.Allocator) ![]u8 {
        const output = try allocator.alloc(u8, self.encodedCapacity());
        errdefer allocator.free(output);
        const encoded = try self.encode(uuid, output);
        // Multibyte encodings are right-aligned in a maximum-width buffer.
        // Compact them before shrinking so the owned allocation starts at the
        // first encoded byte rather than at the unused prefix.
        @memmove(output[0..encoded.len], encoded);
        return allocator.realloc(output, encoded.len);
    }

    pub fn decode(self: *const Encoder, input: []const u8) DecodeError!Uuid {
        switch (self.*) {
            .default => return decodeBase57(input),
            .alphabet => |*alphabet| return decodeAlphabet(alphabet, input),
        }
    }

    pub fn encodedLen(self: *const Encoder) usize {
        return switch (self.*) {
            .default => default_encoded_len,
            .alphabet => |alphabet| alphabet.encoded_len,
        };
    }

    pub fn encodedCapacity(self: *const Encoder) usize {
        return switch (self.*) {
            .default => default_encoded_len,
            .alphabet => |alphabet| alphabet.encodedCapacity(),
        };
    }

    pub fn isDefault(self: *const Encoder) bool {
        return self.* == .default;
    }
};

/// Type-erased interface for user-defined encoders. The pointee must outlive
/// the interface. Implementations write into the supplied output buffer and
/// are invoked through a const pointer.
pub const EncoderInterface = struct {
    context: *const anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        encode: *const fn (*const anyopaque, Uuid, []u8) EncodeError![]const u8,
        decode: *const fn (*const anyopaque, []const u8) DecodeError!Uuid,
    };

    pub fn from(pointer: anytype) EncoderInterface {
        const Ptr = @TypeOf(pointer);
        comptime {
            if (@typeInfo(Ptr) != .pointer) @compileError("EncoderInterface.from requires a pointer");
        }
        return .{
            .context = @ptrCast(pointer),
            .vtable = &.{
                .encode = struct {
                    fn call(context: *const anyopaque, uuid: Uuid, output: []u8) EncodeError![]const u8 {
                        const Child = @typeInfo(Ptr).pointer.child;
                        const self: *const Child = @ptrCast(@alignCast(context));
                        return self.encode(uuid, output);
                    }
                }.call,
                .decode = struct {
                    fn call(context: *const anyopaque, input: []const u8) DecodeError!Uuid {
                        const Child = @typeInfo(Ptr).pointer.child;
                        const self: *const Child = @ptrCast(@alignCast(context));
                        return self.decode(input);
                    }
                }.call,
            },
        };
    }

    pub fn encode(self: EncoderInterface, uuid: Uuid, output: []u8) EncodeError![]const u8 {
        return self.vtable.encode(self.context, uuid, output);
    }

    pub fn decode(self: EncoderInterface, input: []const u8) DecodeError!Uuid {
        return self.vtable.decode(self.context, input);
    }
};

pub fn encode(uuid: Uuid, output: []u8) EncodeError![]const u8 {
    return encodeBase57(uuid, output);
}

pub fn encodeAlloc(uuid: Uuid, allocator: std.mem.Allocator) ![]u8 {
    return default_encoder.encodeAlloc(uuid, allocator);
}

pub fn decode(input: []const u8) DecodeError!Uuid {
    return decodeBase57(input);
}

fn encodeBase57(uuid: Uuid, output: []u8) EncodeError![]const u8 {
    if (output.len < default_encoded_len) return error.OutputTooSmall;
    const buffer: *[default_encoded_len]u8 = output[0..default_encoded_len];
    var number = U128.fromBytes(&uuid);

    // Split into 10 + 10 + 2 digits. Each group uses one 128/64 division;
    // divisions inside a group are by the compile-time constant 57.
    var result = number.quoRem64(b57_max_u64_divisor);
    number = result.quotient;
    var remainder = result.remainder;
    buffer[21] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[20] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[19] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[18] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[17] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[16] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[15] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[14] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[13] = default_alphabet[@intCast(remainder % 57)];
    buffer[12] = default_alphabet[@intCast(remainder / 57)];

    result = number.quoRem64(b57_max_u64_divisor);
    number = result.quotient;
    remainder = result.remainder;
    buffer[11] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[10] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[9] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[8] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[7] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[6] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[5] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[4] = default_alphabet[@intCast(remainder % 57)];
    remainder /= 57;
    buffer[3] = default_alphabet[@intCast(remainder % 57)];
    buffer[2] = default_alphabet[@intCast(remainder / 57)];

    buffer[1] = default_alphabet[@intCast(number.lo % 57)];
    buffer[0] = default_alphabet[@intCast(number.lo / 57)];
    return buffer;
}

fn decodeBase57(input: []const u8) DecodeError!Uuid {
    const number = try decodeAscii(input, &default_reverse, 57, 10, b57_max_u64_divisor);
    var uuid: Uuid = undefined;
    number.toBytes(&uuid);
    return uuid;
}

fn decodeAscii(
    input: []const u8,
    reverse: *const [256]u8,
    base: u64,
    max_digits: u8,
    max_divisor: u64,
) DecodeError!U128 {
    var number = U128.zero;
    var group: u64 = 0;
    var digits: u8 = 0;

    for (input) |byte| {
        const index = reverse[byte];
        if (index == alphabet_mod.invalid_index) return error.InvalidCharacter;
        group = group * base + index;
        digits += 1;
        if (digits == max_digits) {
            number = number.mulAdd64(max_divisor, group) orelse return error.OutOfRange;
            group = 0;
            digits = 0;
        }
    }
    return number.mulAddDigits(base, group, digits) orelse return error.OutOfRange;
}

fn encodeAlphabet(alphabet: *const Alphabet, uuid: Uuid, output: []u8) EncodeError![]const u8 {
    const capacity = alphabet.encodedCapacity();
    if (output.len < capacity) return error.OutputTooSmall;
    var number = U128.fromBytes(&uuid);
    const base: u64 = @intCast(alphabet.chars.len);

    if (alphabet.max_bytes == 1) {
        var position = alphabet.encoded_len;
        while (number.hi != 0) {
            const result = number.quoRem64(alphabet.max_divisor);
            number = result.quotient;
            var remainder = result.remainder;
            var count: u8 = 0;
            while (count < alphabet.max_digits and position > 0) : (count += 1) {
                position -= 1;
                output[position] = @intCast(alphabet.chars[@intCast(remainder % base)]);
                remainder /= base;
            }
        }
        var remainder = number.lo;
        while (remainder != 0 and position > 0) {
            position -= 1;
            output[position] = @intCast(alphabet.chars[@intCast(remainder % base)]);
            remainder /= base;
        }
        while (position > 0) {
            position -= 1;
            output[position] = @intCast(alphabet.chars[0]);
        }
        return output[0..alphabet.encoded_len];
    }

    const encoded_runes = alphabet.packed_runes.?;
    var position = capacity;
    var digits_left = alphabet.encoded_len;
    while (number.hi != 0 and digits_left > 0) {
        const result = number.quoRem64(alphabet.max_divisor);
        number = result.quotient;
        var remainder = result.remainder;
        var count: u8 = 0;
        while (count < alphabet.max_digits and digits_left > 0) : (count += 1) {
            const rune = encoded_runes[@intCast(remainder % base)];
            remainder /= base;
            digits_left -= 1;
            position -= rune.len;
            @memcpy(output[position .. position + rune.len], rune.bytes[0..rune.len]);
        }
    }
    var remainder = number.lo;
    while (remainder != 0 and digits_left > 0) {
        const rune = encoded_runes[@intCast(remainder % base)];
        remainder /= base;
        digits_left -= 1;
        position -= rune.len;
        @memcpy(output[position .. position + rune.len], rune.bytes[0..rune.len]);
    }
    const zero = encoded_runes[0];
    while (digits_left > 0) {
        digits_left -= 1;
        position -= zero.len;
        @memcpy(output[position .. position + zero.len], zero.bytes[0..zero.len]);
    }
    return output[position..capacity];
}

fn decodeAlphabet(alphabet: *const Alphabet, input: []const u8) DecodeError!Uuid {
    const number = if (alphabet.reverse) |reverse|
        try decodeAscii(input, reverse, @intCast(alphabet.chars.len), alphabet.max_digits, alphabet.max_divisor)
    else
        try decodeRunes(alphabet, input);

    var uuid: Uuid = undefined;
    number.toBytes(&uuid);
    return uuid;
}

fn decodeRunes(alphabet: *const Alphabet, input: []const u8) DecodeError!U128 {
    var number = U128.zero;
    var group: u64 = 0;
    var digits: u8 = 0;
    const base: u64 = @intCast(alphabet.chars.len);
    var offset: usize = 0;

    while (offset < input.len) {
        const decoded = @import("utf8.zig").decodeAt(input, offset);
        if (!decoded.valid) return error.InvalidCharacter;
        const index = alphabet.indexOf(decoded.value) orelse return error.InvalidCharacter;
        group = group * base + index;
        digits += 1;
        offset += decoded.len;
        if (digits == alphabet.max_digits) {
            number = number.mulAdd64(alphabet.max_divisor, group) orelse return error.OutOfRange;
            group = 0;
            digits = 0;
        }
    }
    return number.mulAddDigits(base, group, digits) orelse return error.OutOfRange;
}

test "default base57 golden and round trip" {
    const uuid = uuid_mod.parse("64d1355f-d052-4bd9-83f4-39b93fb1c01f") catch unreachable;
    var output: [22]u8 = undefined;
    const encoded = try encodeBase57(uuid, &output);
    try std.testing.expectEqualStrings("KwSysDpxcBU9FNhGkn2dCf", encoded);
    try std.testing.expectEqual(uuid, try decodeBase57(encoded));
    try std.testing.expectError(error.OutputTooSmall, encodeBase57(uuid, output[0..21]));
}

test "short decode zero-pads and empty decode is nil" {
    try std.testing.expectEqual(uuid_mod.nil, try decodeBase57(""));
    const uuid = try decodeBase57("3");
    try std.testing.expectEqual(@as(u8, 0), uuid[0]);
    var output: [22]u8 = undefined;
    try std.testing.expectEqualStrings("2222222222222222222223", try encodeBase57(uuid, &output));
}

test "decode rejects invalid characters and overflow" {
    try std.testing.expectError(error.InvalidCharacter, decodeBase57("1lIO022222222222222222"));
    try std.testing.expectError(error.OutOfRange, decodeBase57("yoANdrf88xUXvwbS5GRbMN"));
}

test "custom base16 matches UUID hex" {
    var encoder = try Encoder.init(std.testing.allocator, "0123456789abcdef");
    defer encoder.deinit(std.testing.allocator);
    const uuid = uuid_mod.parse("cfbff0d1-9375-5685-968c-48ce8b15ae17") catch unreachable;
    var output: [32]u8 = undefined;
    try std.testing.expectEqualStrings("cfbff0d193755685968c48ce8b15ae17", try encoder.encode(uuid, &output));
    try std.testing.expectEqual(uuid, try encoder.decode("cfbff0d193755685968c48ce8b15ae17"));
}

test "encoder interface supports built-in and custom implementations" {
    const builtin = EncoderInterface.from(&default_encoder);
    const uuid = uuid_mod.nil;
    var output: [22]u8 = undefined;
    try std.testing.expectEqualStrings("2222222222222222222222", try builtin.encode(uuid, &output));
    try std.testing.expectEqual(uuid, try builtin.decode("2222222222222222222222"));
}
