const std = @import("std");
const U128 = @import("u128.zig").U128;
const utf8 = @import("utf8.zig");

pub const default_alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
pub const invalid_index = std.math.maxInt(u8);

pub const AlphabetError = error{OutOfMemory} || error{AlphabetTooSmall};

pub const PackedRune = struct {
    bytes: [4]u8,
    len: u3,
};

/// A sorted, deduplicated alphabet plus lookup tables for encoding and
/// decoding. The value owns its allocations and must be deinitialized exactly
/// once with the allocator passed to init.
pub const Alphabet = struct {
    chars: []u21,
    encoded_len: u8,
    max_bytes: u3,
    max_digits: u8,
    max_divisor: u64,
    reverse: ?*[256]u8,
    packed_runes: ?[]PackedRune,
    rune_index: ?[]u8,
    min_rune: u21,

    pub fn init(allocator: std.mem.Allocator, text: []const u8) AlphabetError!Alphabet {
        var runes = try allocator.alloc(u21, text.len);
        errdefer allocator.free(runes);

        // Go converts malformed UTF-8 in []rune(s) to U+FFFD. Preserve that
        // behavior for alphabet construction while still accepting arbitrary
        // byte slices from Zig callers.
        var count: usize = 0;
        var offset: usize = 0;
        while (offset < text.len) {
            const decoded = utf8.decodeAt(text, offset);
            runes[count] = decoded.value;
            count += 1;
            offset += decoded.len;
        }

        if (count < 2) return error.AlphabetTooSmall;
        std.mem.sort(u21, runes[0..count], {}, lessThan);
        runes = try allocator.realloc(runes, count);

        var unique: usize = 1;
        var i: usize = 1;
        while (i < count) : (i += 1) {
            if (runes[i] != runes[unique - 1]) {
                runes[unique] = runes[i];
                unique += 1;
            }
        }
        if (unique < 2) return error.AlphabetTooSmall;
        if (unique != count) runes = try allocator.realloc(runes, unique);
        const chars = runes[0..unique];

        var max_bytes: u3 = 1;
        for (chars) |rune| max_bytes = @max(max_bytes, utf8.encodedLen(rune));

        var reverse: ?*[256]u8 = null;
        errdefer if (reverse) |table| allocator.destroy(table);
        var packed_runes: ?[]PackedRune = null;
        errdefer if (packed_runes) |values| allocator.free(values);
        var rune_index: ?[]u8 = null;
        errdefer if (rune_index) |table| allocator.free(table);

        if (max_bytes == 1) {
            const table = try allocator.create([256]u8);
            table.* = @splat(invalid_index);
            for (chars, 0..) |rune, index| table[@as(u8, @intCast(rune))] = @intCast(index);
            reverse = table;
        } else {
            const values = try allocator.alloc(PackedRune, chars.len);
            for (chars, 0..) |rune, index| {
                var buffer: [4]u8 = undefined;
                const len = utf8.encode(rune, &buffer);
                values[index] = .{ .bytes = buffer, .len = len };
            }
            packed_runes = values;

            const min_rune = chars[0];
            const spread = @as(usize, chars[chars.len - 1]) - @as(usize, min_rune) + 1;
            if (spread <= 4096 and chars.len <= invalid_index) {
                const table = try allocator.alloc(u8, spread);
                @memset(table, invalid_index);
                for (chars, 0..) |rune, index| {
                    table[@as(usize, rune) - @as(usize, min_rune)] = @intCast(index);
                }
                rune_index = table;
            }
        }

        const base: u64 = @intCast(chars.len);
        const power = maxPow(base);
        return .{
            .chars = chars,
            .encoded_len = digitCount(base),
            .max_bytes = max_bytes,
            .max_digits = power.digits,
            .max_divisor = power.value,
            .reverse = reverse,
            .packed_runes = packed_runes,
            .rune_index = rune_index,
            .min_rune = chars[0],
        };
    }

    pub fn deinit(self: *Alphabet, allocator: std.mem.Allocator) void {
        allocator.free(self.chars);
        if (self.reverse) |table| allocator.destroy(table);
        if (self.packed_runes) |values| allocator.free(values);
        if (self.rune_index) |table| allocator.free(table);
        self.* = undefined;
    }

    pub fn isDefault(self: *const Alphabet) bool {
        if (self.chars.len != default_alphabet.len) return false;
        for (self.chars, default_alphabet) |rune, byte| {
            if (rune != byte) return false;
        }
        return true;
    }

    pub fn indexOf(self: *const Alphabet, rune: u21) ?usize {
        if (self.reverse) |table| {
            if (rune > 255) return null;
            const index = table[@as(u8, @intCast(rune))];
            return if (index == invalid_index) null else index;
        }

        if (self.rune_index) |table| {
            if (rune < self.min_rune) return null;
            const offset = @as(usize, rune) - @as(usize, self.min_rune);
            if (offset >= table.len) return null;
            const index = table[offset];
            return if (index == invalid_index) null else index;
        }

        var left: usize = 0;
        var right: usize = self.chars.len;
        while (left < right) {
            const middle = left + (right - left) / 2;
            if (self.chars[middle] < rune) {
                left = middle + 1;
            } else {
                right = middle;
            }
        }
        if (left == self.chars.len or self.chars[left] != rune) return null;
        return left;
    }

    /// Exact number of base-N digits needed for any 128-bit value. This is
    /// the smallest n for which base^n >= 2^128.
    pub fn digitCount(base: u64) u8 {
        std.debug.assert(base >= 2);
        var power = U128.one;
        var digits: u8 = 0;
        while (!power.eql(U128.max)) {
            const result = power.mul64(base);
            digits += 1;
            if (result.overflow) return digits;
            power = result.value;
        }
        return digits;
    }

    pub fn encodedCapacity(self: *const Alphabet) usize {
        return @as(usize, self.encoded_len) * @as(usize, self.max_bytes);
    }
};

const Power = struct {
    value: u64,
    digits: u8,
};

fn maxPow(base: u64) Power {
    var value = base;
    var digits: u8 = 1;
    while (true) {
        const result = @mulWithOverflow(value, base);
        if (result[1] != 0) break;
        value = result[0];
        digits += 1;
    }
    return .{ .value = value, .digits = digits };
}

fn lessThan(_: void, a: u21, b: u21) bool {
    return a < b;
}

test "alphabet sorts and deduplicates" {
    var alphabet = try Alphabet.init(std.testing.allocator, "baacb");
    defer alphabet.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(u21, &.{ 'a', 'b', 'c' }, alphabet.chars);
    try std.testing.expectEqual(@as(?usize, 1), alphabet.indexOf('b'));
    try std.testing.expectEqual(@as(?usize, null), alphabet.indexOf('z'));
}

test "default alphabet identity is order-independent after normalization" {
    var alphabet = try Alphabet.init(std.testing.allocator, default_alphabet);
    defer alphabet.deinit(std.testing.allocator);
    try std.testing.expect(alphabet.isDefault());
}

test "encoded length is exact at power-of-two boundaries" {
    try std.testing.expectEqual(@as(u8, 128), Alphabet.digitCount(2));
    try std.testing.expectEqual(@as(u8, 64), Alphabet.digitCount(4));
    try std.testing.expectEqual(@as(u8, 32), Alphabet.digitCount(16));
    try std.testing.expectEqual(@as(u8, 22), Alphabet.digitCount(57));
    try std.testing.expectEqual(@as(u8, 11), Alphabet.digitCount(4096));
}
