const std = @import("std");

pub const ParseError = error{InvalidUuid};

/// RFC 9562 UUID bytes in network (big-endian) order.
pub const Uuid = [16]u8;

pub const nil: Uuid = @splat(0);

pub const name_space_dns: Uuid = .{
    0x6b, 0xa7, 0xb8, 0x10, 0x9d, 0xad, 0x11, 0xd1,
    0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
};

pub const name_space_url: Uuid = .{
    0x6b, 0xa7, 0xb8, 0x11, 0x9d, 0xad, 0x11, 0xd1,
    0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
};

pub const name_space_oid: Uuid = .{
    0x6b, 0xa7, 0xb8, 0x12, 0x9d, 0xad, 0x11, 0xd1,
    0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
};

pub const name_space_x500: Uuid = .{
    0x6b, 0xa7, 0xb8, 0x14, 0x9d, 0xad, 0x11, 0xd1,
    0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
};

/// Parses canonical, compact, braced, and urn:uuid forms. Hexadecimal digits
/// are case-insensitive, matching Go's uuid.Parse.
pub fn parse(input: []const u8) ParseError!Uuid {
    var source = input;
    if (source.len >= 2 and source[0] == '{' and source[source.len - 1] == '}') {
        source = source[1 .. source.len - 1];
    } else if (source.len >= 9 and std.ascii.startsWithIgnoreCase(source, "urn:uuid:")) {
        source = source[9..];
    }

    var uuid: Uuid = nil;
    if (source.len == 36) {
        for ([_]usize{ 8, 13, 18, 23 }) |position| {
            if (source[position] != '-') return error.InvalidUuid;
        }
        var byte_index: usize = 0;
        var offset: usize = 0;
        while (offset < source.len) {
            if (source[offset] == '-') {
                offset += 1;
                continue;
            }
            const high = hexValue(source[offset]) orelse return error.InvalidUuid;
            const low = hexValue(source[offset + 1]) orelse return error.InvalidUuid;
            uuid[byte_index] = (high << 4) | low;
            byte_index += 1;
            offset += 2;
        }
        if (byte_index != 16) return error.InvalidUuid;
        return uuid;
    }

    if (source.len != 32) return error.InvalidUuid;
    for (&uuid, 0..) |*byte, index| {
        const high = hexValue(source[index * 2]) orelse return error.InvalidUuid;
        const low = hexValue(source[index * 2 + 1]) orelse return error.InvalidUuid;
        byte.* = (high << 4) | low;
    }
    return uuid;
}

pub fn format(uuid: Uuid) [36]u8 {
    var output: [36]u8 = undefined;
    formatInto(uuid, &output);
    return output;
}

pub fn formatInto(uuid: Uuid, output: *[36]u8) void {
    const hex = "0123456789abcdef";
    var offset: usize = 0;
    for (uuid, 0..) |byte, index| {
        output[offset] = hex[byte >> 4];
        output[offset + 1] = hex[byte & 0x0f];
        offset += 2;
        if (index == 3 or index == 5 or index == 7 or index == 9) {
            output[offset] = '-';
            offset += 1;
        }
    }
}

pub fn formatAlloc(uuid: Uuid, allocator: std.mem.Allocator) ![]u8 {
    return allocator.dupe(u8, &format(uuid));
}

pub fn version(uuid: Uuid) u4 {
    return @truncate(uuid[6] >> 4);
}

pub fn variant(uuid: Uuid) u2 {
    return @truncate(uuid[8] >> 6);
}

/// Returns the Unix millisecond timestamp for a v7 UUID, or null for other
/// versions. This reads the first 48 bits directly, as recommended by RFC 9562.
pub fn timestampMsV7(uuid: Uuid) ?i64 {
    if (version(uuid) != 7) return null;
    var milliseconds: u64 = 0;
    for (uuid[0..6]) |byte| milliseconds = (milliseconds << 8) | byte;
    return @intCast(milliseconds);
}

fn hexValue(byte: u8) ?u8 {
    return switch (byte) {
        '0'...'9' => byte - '0',
        'a'...'f' => byte - 'a' + 10,
        'A'...'F' => byte - 'A' + 10,
        else => null,
    };
}

test "UUID parse accepts all Go forms" {
    const canonical = "f81d4fae-7dec-11d0-a765-00a0c91e6bf6";
    const expected = parse(canonical) catch unreachable;
    for ([_][]const u8{
        canonical,
        "F81D4FAE-7DEC-11D0-A765-00A0C91E6BF6",
        "f81d4fae7dec11d0a76500a0c91e6bf6",
        "{f81d4fae-7dec-11d0-a765-00a0c91e6bf6}",
        "urn:uuid:f81d4fae-7dec-11d0-a765-00a0c91e6bf6",
    }) |text| {
        try std.testing.expectEqual(expected, try parse(text));
    }
    try std.testing.expectEqualSlices(u8, canonical, &format(expected));
    try std.testing.expectError(error.InvalidUuid, parse("not-a-uuid"));
}

test "v7 timestamp accessor" {
    const uuid = parse("0198f94b-6f80-7000-8000-000000000000") catch unreachable;
    try std.testing.expectEqual(@as(?i64, 1756529127296), timestampMsV7(uuid));
    try std.testing.expectEqual(@as(?i64, null), timestampMsV7(nil));
}
