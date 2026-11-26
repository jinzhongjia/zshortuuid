const std = @import("std");
const shortuuid = @import("zshortuuid");
const vectors = @import("go_vectors.zig");
const goldens = @import("go_goldens.zig");

test "all 116 upstream Go encoding vectors" {
    for (vectors.vectors) |vector| {
        const uuid = try shortuuid.parse(vector.uuid);
        var output: [22]u8 = undefined;
        const encoded = try shortuuid.encode(uuid, &output);
        try std.testing.expectEqualStrings(vector.shortuuid, encoded);
    }
}

test "all 116 upstream Go decoding vectors" {
    for (vectors.vectors) |vector| {
        const expected = try shortuuid.parse(vector.uuid);
        const actual = try shortuuid.decode(vector.shortuuid);
        try std.testing.expectEqual(expected, actual);
    }
}

test "upstream decode error vectors" {
    try std.testing.expectError(error.OutOfRange, shortuuid.decode("yoANdrf88xUXvwbS5GRbMN"));
    try std.testing.expectError(error.OutOfRange, shortuuid.decode("tWkeanmnjjupCMcjnUsfef"));
    try std.testing.expectError(error.InvalidCharacter, shortuuid.decode("1lIO022222222222222222"));
    try std.testing.expectError(error.InvalidCharacter, shortuuid.decode("0a6hrgRGNfQ57QMHZdNYAg"));
}

test "upstream UUIDv5 name and namespace vectors" {
    for (goldens.name_vectors) |vector| {
        const namespace = try shortuuid.parse(vector.namespace);
        try std.testing.expectEqualStrings(vector.shortuuid, &shortuuid.newV5(namespace, vector.name));
    }
}

test "upstream guessed namespace vectors" {
    const cases = [_]struct { name: []const u8, expected: []const u8 }{
        .{ .name = "http://www.example.com/", .expected = "nzUQAfy7CW4Dd4kzLguPSV" },
        .{ .name = "HTTP://www.example.com/", .expected = "N9ZezvXJcoXvKzwiNmGYmH" },
        .{ .name = "Https://www.example.com/", .expected = "jSz34Z6QzADzy93ywucXMv" },
        .{ .name = "example.com/", .expected = "kueUMiGUbGccYhpZK8Czat" },
    };
    for (cases) |case| {
        const encoded = try shortuuid.newWithNamespace(std.testing.io, case.name);
        try std.testing.expectEqualStrings(case.expected, &encoded);
    }
    const first = try shortuuid.newWithNamespace(std.testing.io, "");
    const second = try shortuuid.newWithNamespace(std.testing.io, "");
    try std.testing.expect(!std.mem.eql(u8, &first, &second));
}

test "upstream custom alphabet golden vectors" {
    const allocator = std.testing.allocator;
    for (goldens.alphabet_vectors) |vector| {
        var encoder = try shortuuid.Encoder.init(allocator, vector.alphabet);
        defer encoder.deinit(allocator);
        const uuid = try shortuuid.parse(vector.uuid);
        const encoded = try encoder.encodeAlloc(uuid, allocator);
        defer allocator.free(encoded);
        try std.testing.expectEqualStrings(vector.shortuuid, encoded);
        try std.testing.expectEqual(uuid, try encoder.decode(encoded));
    }
}

test "default alphabet selects specialized encoder" {
    const allocator = std.testing.allocator;
    var encoder = try shortuuid.Encoder.init(allocator, shortuuid.default_alphabet);
    defer encoder.deinit(allocator);
    try std.testing.expect(encoder.isDefault());

    var reordered = try shortuuid.Encoder.init(allocator, "zyxwvutsrqponmkjihgfedcbaZYXWVUTSRQPNMLKJHGFEDCBA98765432");
    defer reordered.deinit(allocator);
    try std.testing.expect(reordered.isDefault());

    var not_default = try shortuuid.Encoder.init(allocator, "!" ++ shortuuid.default_alphabet[0 .. shortuuid.default_alphabet.len - 1]);
    defer not_default.deinit(allocator);
    try std.testing.expect(!not_default.isDefault());
}

test "alphabet normalization and minimum size" {
    const allocator = std.testing.allocator;
    const uuid = try shortuuid.parse("e9ae9ba7-4fb1-4a6d-bbca-5315ed438371");
    var expected = try shortuuid.Encoder.init(allocator, "0123456789abcdef");
    defer expected.deinit(allocator);
    const expected_encoded = try expected.encodeAlloc(uuid, allocator);
    defer allocator.free(expected_encoded);

    for ([_][]const u8{ "fedcba9876543210", "0123456789abcdefabcdef" }) |alphabet| {
        var encoder = try shortuuid.Encoder.init(allocator, alphabet);
        defer encoder.deinit(allocator);
        const encoded = try encoder.encodeAlloc(uuid, allocator);
        defer allocator.free(encoded);
        try std.testing.expectEqualStrings(expected_encoded, encoded);
    }

    for ([_][]const u8{ "", "a", "aaa" }) |alphabet| {
        try std.testing.expectError(error.AlphabetTooSmall, shortuuid.Encoder.init(allocator, alphabet));
    }
}

test "custom alphabet output buffer contract" {
    const allocator = std.testing.allocator;
    var encoder = try shortuuid.Encoder.init(allocator, "うえ");
    defer encoder.deinit(allocator);
    try std.testing.expectError(error.OutputTooSmall, encoder.encode(shortuuid.nil, &.{}));
    try std.testing.expectError(error.OutputTooSmall, shortuuid.encode(shortuuid.nil, &.{}));
}

test "newWithAlphabet generates v4 and round trips" {
    const allocator = std.testing.allocator;
    const alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxy=";
    var encoder = try shortuuid.Encoder.init(allocator, alphabet);
    defer encoder.deinit(allocator);

    const encoded = try shortuuid.newWithAlphabet(std.testing.io, allocator, alphabet);
    defer allocator.free(encoded);
    const uuid = try encoder.decode(encoded);
    try std.testing.expectEqual(@as(u4, 4), shortuuid.version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), shortuuid.variant(uuid));
}

test "newWithEncoder supports user implementations" {
    var hex = HexEncoder{};
    const encoder = shortuuid.EncoderInterface.from(&hex);
    var output: [32]u8 = undefined;
    const encoded = try shortuuid.newWithEncoder(std.testing.io, encoder, &output);
    const uuid = try shortuuid.parse(encoded);
    try std.testing.expectEqual(@as(u4, 4), shortuuid.version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), shortuuid.variant(uuid));
    try std.testing.expectEqual(uuid, try encoder.decode(encoded));
}

test "default base57 handles 128-bit boundaries" {
    const maximum: shortuuid.Uuid = @splat(0xff);
    var output: [22]u8 = undefined;
    const encoded = try shortuuid.encode(maximum, &output);
    try std.testing.expectEqual(maximum, try shortuuid.decode(encoded));
    try std.testing.expectError(error.OutOfRange, shortuuid.decode("zzzzzzzzzzzzzzzzzzzzzz"));
    try std.testing.expectEqual(shortuuid.nil, try shortuuid.decode("2222222222222222222222222222222222222222"));
}

test "base2 custom alphabet handles the full 128-bit range" {
    const allocator = std.testing.allocator;
    var encoder = try shortuuid.Encoder.init(allocator, "ba");
    defer encoder.deinit(allocator);
    const maximum: shortuuid.Uuid = @splat(0xff);
    const encoded = try encoder.encodeAlloc(maximum, allocator);
    defer allocator.free(encoded);
    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    try std.testing.expectEqual(maximum, try encoder.decode(encoded));
    const zero = try encoder.encodeAlloc(shortuuid.nil, allocator);
    defer allocator.free(zero);
    const expected_zero: [128]u8 = @splat('a');
    try std.testing.expectEqualStrings(&expected_zero, zero);
}

test "consecutive random IDs differ and decode" {
    const first = try shortuuid.new(std.testing.io);
    const second = try shortuuid.new(std.testing.io);
    try std.testing.expect(!std.mem.eql(u8, &first, &second));
    const uuid = try shortuuid.decode(&first);
    try std.testing.expectEqual(@as(u4, 4), shortuuid.version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), shortuuid.variant(uuid));
}

test "generic encoder matches independent 256-bit reference" {
    const allocator = std.testing.allocator;
    const alphabets = [_][]const u8{
        shortuuid.default_alphabet,
        "0123456789abcdef",
        "abc",
        "うえ",
        "うえおなにぬねのウエオナニヌネノ",
        "0123456789abcde中",
        "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghiうえおなにぬねのウエオナニヌネノ",
    };
    const uuids = [_]shortuuid.Uuid{
        shortuuid.nil,
        @splat(0xff),
        .{ 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0 },
        .{ 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
        try shortuuid.parse("64d1355f-d052-4bd9-83f4-39b93fb1c01f"),
        try shortuuid.parse("e9ae9ba7-4fb1-4a6d-bbca-5315ed438374"),
    };

    for (alphabets) |text| {
        var alphabet = try shortuuid.Alphabet.init(allocator, text);
        defer alphabet.deinit(allocator);
        var encoder = try shortuuid.Encoder.init(allocator, text);
        defer encoder.deinit(allocator);

        for (uuids) |uuid| {
            const expected = try referenceEncode(allocator, &alphabet, uuid);
            defer allocator.free(expected);
            const actual = try encoder.encodeAlloc(uuid, allocator);
            defer allocator.free(actual);
            try std.testing.expectEqualStrings(expected, actual);
        }
    }
}

test "generic decoder matches independent 256-bit reference" {
    const allocator = std.testing.allocator;
    const alphabets = [_][]const u8{
        shortuuid.default_alphabet,
        "0123456789abcdef",
        "うえおなにぬねのウエオナニヌネノ",
        "0123456789abcde中",
        "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghiうえおなにぬねのウエオナニヌネノ",
        "うえ",
    };
    for (alphabets) |text| {
        var alphabet = try shortuuid.Alphabet.init(allocator, text);
        defer alphabet.deinit(allocator);
        var encoder = try shortuuid.Encoder.init(allocator, text);
        defer encoder.deinit(allocator);
        var input: std.ArrayList(u8) = .empty;
        defer input.deinit(allocator);

        for (0..3 * @as(usize, alphabet.max_digits) + 3) |length| {
            for ([_]bool{ false, true }) |leading_zero| {
                input.clearRetainingCapacity();
                for (0..length) |index| {
                    const rune = alphabet.chars[(index * 7 + 3) % alphabet.chars.len];
                    var buffer: [4]u8 = undefined;
                    const byte_len = try std.unicode.utf8Encode(rune, &buffer);
                    try input.appendSlice(allocator, buffer[0..byte_len]);
                }
                if (leading_zero and length != 0) {
                    input.clearRetainingCapacity();
                    var buffer: [4]u8 = undefined;
                    const byte_len = try std.unicode.utf8Encode(alphabet.chars[0], &buffer);
                    try input.appendSlice(allocator, buffer[0..byte_len]);
                    for (1..length) |index| {
                        const rune = alphabet.chars[(index * 7 + 3) % alphabet.chars.len];
                        const rune_len = try std.unicode.utf8Encode(rune, &buffer);
                        try input.appendSlice(allocator, buffer[0..rune_len]);
                    }
                }

                var reference = U256{ .limbs = .{ 0, 0, 0, 0 } };
                var view = try std.unicode.Utf8View.init(input.items);
                var iterator = view.iterator();
                while (iterator.nextCodepoint()) |rune| {
                    const index = std.mem.indexOfScalar(u21, alphabet.chars, rune) orelse return error.TestUnexpectedResult;
                    reference.mulAdd(@intCast(alphabet.chars.len), @intCast(index));
                }
                const fits = reference.limbs[2] == 0 and reference.limbs[3] == 0;
                if (!fits) {
                    try std.testing.expectError(error.OutOfRange, encoder.decode(input.items));
                } else {
                    var expected: shortuuid.Uuid = undefined;
                    std.mem.writeInt(u64, expected[0..8], reference.limbs[1], .big);
                    std.mem.writeInt(u64, expected[8..16], reference.limbs[0], .big);
                    try std.testing.expectEqual(expected, try encoder.decode(input.items));
                }
            }
        }

        for ([_][]const u8{ "#", "日", "\xff" }) |bad| {
            var buffer: [8]u8 = undefined;
            const first_len = try std.unicode.utf8Encode(alphabet.chars[0], &buffer);
            var invalid: std.ArrayList(u8) = .empty;
            defer invalid.deinit(allocator);
            try invalid.appendSlice(allocator, buffer[0..first_len]);
            try invalid.appendSlice(allocator, bad);
            try std.testing.expectError(error.InvalidCharacter, encoder.decode(invalid.items));
        }
    }
}

test "encoded length is exact for every base from 2 through 4096" {
    var base: u64 = 2;
    while (base <= 4096) : (base += 1) {
        var power = U256.one;
        var expected: u8 = 0;
        while (power.limbs[2] == 0 and power.limbs[3] == 0) : (expected += 1) {
            power.mulSmall(base);
        }
        try std.testing.expectEqual(expected, shortuuid.Alphabet.digitCount(base));
    }
}

test "allocated encoders and encoded strings do not leak" {
    const allocator = std.testing.allocator;
    var encoder = try shortuuid.Encoder.init(allocator, "0123456789abcdef");
    defer encoder.deinit(allocator);
    const allocated = try encoder.encodeAlloc(shortuuid.nil, allocator);
    defer allocator.free(allocated);
    const default_allocated = try shortuuid.encodeAlloc(shortuuid.nil, allocator);
    defer allocator.free(default_allocated);
    const formatted = try shortuuid.formatAlloc(shortuuid.nil, allocator);
    defer allocator.free(formatted);
}

test "encoder initialization cleans up on every allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, testEncoderAllocationFailures, .{});
}

fn testEncoderAllocationFailures(allocator: std.mem.Allocator) !void {
    var encoder = try shortuuid.Encoder.init(allocator, "うえおなにぬねのウエオナニヌネノ");
    defer encoder.deinit(allocator);
    const encoded = try encoder.encodeAlloc(shortuuid.nil, allocator);
    defer allocator.free(encoded);
    try std.testing.expectEqual(shortuuid.nil, try encoder.decode(encoded));
}

const HexEncoder = struct {
    pub fn encode(self: HexEncoder, uuid: shortuuid.Uuid, output: []u8) shortuuid.EncodeError![]const u8 {
        _ = self;
        if (output.len < 32) return error.OutputTooSmall;
        const hex = "0123456789abcdef";
        for (uuid, 0..) |byte, index| {
            output[index * 2] = hex[byte >> 4];
            output[index * 2 + 1] = hex[byte & 0x0f];
        }
        return output[0..32];
    }

    pub fn decode(self: HexEncoder, input: []const u8) shortuuid.DecodeError!shortuuid.Uuid {
        _ = self;
        return shortuuid.parse(input) catch return error.InvalidCharacter;
    }
};

fn referenceEncode(allocator: std.mem.Allocator, alphabet: *const shortuuid.Alphabet, uuid: shortuuid.Uuid) ![]u8 {
    var value = U256{ .limbs = .{
        std.mem.readInt(u64, uuid[8..16], .big),
        std.mem.readInt(u64, uuid[0..8], .big),
        0,
        0,
    } };
    var digits: [128]usize = undefined;
    const base: u64 = @intCast(alphabet.chars.len);
    for (0..alphabet.encoded_len) |index| digits[index] = value.divSmall(base);

    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(allocator);
    var index = alphabet.encoded_len;
    while (index > 0) {
        index -= 1;
        var buffer: [4]u8 = undefined;
        const len = try std.unicode.utf8Encode(alphabet.chars[digits[index]], &buffer);
        try output.appendSlice(allocator, buffer[0..len]);
    }
    return output.toOwnedSlice(allocator);
}

/// Independent fixed-width oracle used only by tests. Inputs in the reference
/// decoder stay below 256 bits, while the library is limited to UUID's 128.
const U256 = struct {
    limbs: [4]u64 = .{ 1, 0, 0, 0 },
    pub const one = U256{};

    fn mulSmall(self: *U256, multiplier: u64) void {
        var carry: u64 = 0;
        for (&self.limbs) |*limb| {
            const product = std.math.mulWide(u64, limb.*, multiplier);
            const sum = @addWithOverflow(@as(u64, @truncate(product)), carry);
            limb.* = sum[0];
            carry = @as(u64, @truncate(product >> 64)) + @intFromBool(sum[1] != 0);
        }
        std.debug.assert(carry == 0);
    }

    fn divSmall(self: *U256, divisor: u64) u64 {
        var remainder: u64 = 0;
        var index = self.limbs.len;
        while (index > 0) {
            index -= 1;
            const numerator = (@as(u128, remainder) << 64) | self.limbs[index];
            const quotient = @divTrunc(numerator, @as(u128, divisor));
            self.limbs[index] = @truncate(quotient);
            remainder = @truncate(numerator - quotient * @as(u128, divisor));
        }
        return remainder;
    }

    fn mulAdd(self: *U256, multiplier: u64, addend: u64) void {
        var carry: u64 = 0;
        var value = addend;
        for (&self.limbs) |*limb| {
            const product = std.math.mulWide(u64, limb.*, multiplier);
            const first = @addWithOverflow(@as(u64, @truncate(product)), carry);
            const second = @addWithOverflow(first[0], value);
            limb.* = second[0];
            carry = @as(u64, @truncate(product >> 64)) +
                @intFromBool(first[1] != 0) + @intFromBool(second[1] != 0);
            value = 0;
        }
        std.debug.assert(carry == 0);
    }
};
