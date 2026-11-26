//! Minimal UTF-8 primitives tailored to this library. Invalid sequences are
//! reported one byte at a time as U+FFFD, matching Go's unicode/utf8 behavior.

const std = @import("std");

pub const replacement_rune: u21 = 0xfffd;

pub const Decoded = struct {
    value: u21,
    len: u3,
    valid: bool,
};

pub fn decodeAt(input: []const u8, offset: usize) Decoded {
    if (offset >= input.len) return .{ .value = replacement_rune, .len = 0, .valid = false };

    const first = input[offset];
    if (first < 0x80) return .{ .value = first, .len = 1, .valid = true };

    if (first >= 0xc2 and first <= 0xdf) {
        if (offset + 1 >= input.len or !isContinuation(input[offset + 1]))
            return invalid();
        const value = (@as(u32, first & 0x1f) << 6) | @as(u32, input[offset + 1] & 0x3f);
        return .{ .value = @intCast(value), .len = 2, .valid = true };
    }

    if (first >= 0xe0 and first <= 0xef) {
        if (offset + 2 >= input.len or
            !isContinuation(input[offset + 1]) or
            !isContinuation(input[offset + 2]))
            return invalid();
        const second = input[offset + 1];
        if ((first == 0xe0 and second < 0xa0) or
            (first == 0xed and second >= 0xa0))
            return invalid();
        const value = (@as(u32, first & 0x0f) << 12) |
            (@as(u32, second & 0x3f) << 6) |
            @as(u32, input[offset + 2] & 0x3f);
        return .{ .value = @intCast(value), .len = 3, .valid = true };
    }

    if (first >= 0xf0 and first <= 0xf4) {
        if (offset + 3 >= input.len or
            !isContinuation(input[offset + 1]) or
            !isContinuation(input[offset + 2]) or
            !isContinuation(input[offset + 3]))
            return invalid();
        const second = input[offset + 1];
        if ((first == 0xf0 and second < 0x90) or
            (first == 0xf4 and second >= 0x90))
            return invalid();
        const value = (@as(u32, first & 0x07) << 18) |
            (@as(u32, second & 0x3f) << 12) |
            (@as(u32, input[offset + 2] & 0x3f) << 6) |
            @as(u32, input[offset + 3] & 0x3f);
        return .{ .value = @intCast(value), .len = 4, .valid = true };
    }

    return invalid();
}

pub fn encodedLen(rune: u21) u3 {
    if (rune < 0x80) return 1;
    if (rune < 0x800) return 2;
    if (rune < 0x10000) return 3;
    return 4;
}

/// Writes a valid Unicode scalar value and returns its byte length.
pub fn encode(rune: u21, out: *[4]u8) u3 {
    const len = encodedLen(rune);
    switch (len) {
        1 => {
            out[0] = @truncate(rune);
        },
        2 => {
            out[0] = @truncate(0xc0 | (rune >> 6));
            out[1] = @truncate(0x80 | (rune & 0x3f));
        },
        3 => {
            out[0] = @truncate(0xe0 | (rune >> 12));
            out[1] = @truncate(0x80 | ((rune >> 6) & 0x3f));
            out[2] = @truncate(0x80 | (rune & 0x3f));
        },
        4 => {
            out[0] = @truncate(0xf0 | (rune >> 18));
            out[1] = @truncate(0x80 | ((rune >> 12) & 0x3f));
            out[2] = @truncate(0x80 | ((rune >> 6) & 0x3f));
            out[3] = @truncate(0x80 | (rune & 0x3f));
        },
        else => unreachable,
    }
    return len;
}

fn invalid() Decoded {
    return .{ .value = replacement_rune, .len = 1, .valid = false };
}

fn isContinuation(byte: u8) bool {
    return byte >= 0x80 and byte <= 0xbf;
}

test "UTF-8 decoding matches scalar boundaries" {
    const testing = std.testing;
    try testing.expectEqual(@as(u21, 'A'), decodeAt("A", 0).value);
    try testing.expectEqual(@as(u21, 'う'), decodeAt("う", 0).value);
    try testing.expectEqual(@as(u21, '😀'), decodeAt("😀", 0).value);

    const invalid_inputs = [_][]const u8{
        "\x80",
        "\xc0\x80",
        "\xe0\x80\x80",
        "\xed\xa0\x80",
        "\xf0\x80\x80\x80",
        "\xf4\x90\x80\x80",
        "\xe2\x82",
    };
    for (invalid_inputs) |input| {
        const decoded = decodeAt(input, 0);
        try testing.expectEqual(replacement_rune, decoded.value);
        try testing.expectEqual(@as(u3, 1), decoded.len);
        try testing.expect(!decoded.valid);
    }
}

test "UTF-8 encoding round trips every width" {
    const testing = std.testing;
    var buffer: [4]u8 = undefined;
    for ([_]u21{ 'A', 0x0080, 0x0800, 'う', 0xffff, 0x10000, 0x10ffff }) |rune| {
        const len = encode(rune, &buffer);
        const decoded = decodeAt(buffer[0..len], 0);
        try testing.expect(decoded.valid);
        try testing.expectEqual(rune, decoded.value);
        try testing.expectEqual(len, decoded.len);
    }
}
