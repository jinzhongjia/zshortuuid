const std = @import("std");
const uuid_mod = @import("uuid.zig");
const encoder_mod = @import("encoder.zig");
const alphabet_mod = @import("alphabet.zig");

pub const Uuid = uuid_mod.Uuid;
pub const ParseError = uuid_mod.ParseError;
pub const Alphabet = alphabet_mod.Alphabet;
pub const AlphabetError = alphabet_mod.AlphabetError;
pub const Encoder = encoder_mod.Encoder;
pub const EncoderInterface = encoder_mod.EncoderInterface;
pub const DefaultEncoder = encoder_mod.DefaultEncoder;
pub const EncodeError = encoder_mod.EncodeError;
pub const DecodeError = encoder_mod.DecodeError;

pub const default_encoder = encoder_mod.default_encoder;
pub const default_alphabet = alphabet_mod.default_alphabet;

pub const name_space_dns = uuid_mod.name_space_dns;
pub const name_space_url = uuid_mod.name_space_url;
pub const name_space_oid = uuid_mod.name_space_oid;
pub const name_space_x500 = uuid_mod.name_space_x500;

pub const nil = uuid_mod.nil;
pub const parse = uuid_mod.parse;
pub const format = uuid_mod.format;
pub const formatInto = uuid_mod.formatInto;
pub const formatAlloc = uuid_mod.formatAlloc;
pub const version = uuid_mod.version;
pub const variant = uuid_mod.variant;
pub const timestampMsV7 = uuid_mod.timestampMsV7;

pub const encode = encoder_mod.encode;
pub const encodeAlloc = encoder_mod.encodeAlloc;
pub const decode = encoder_mod.decode;

pub const NewError = std.Io.RandomSecureError || error{TimestampOutOfRange};

/// Generates a random UUIDv4 and returns its fixed-width base57 encoding.
/// No heap allocation is performed.
pub fn new(io: std.Io) std.Io.RandomSecureError![22]u8 {
    return newV4(io);
}

pub fn newV4(io: std.Io) std.Io.RandomSecureError![22]u8 {
    return encodeFixed(try uuidV4(io));
}

/// Generates a monotonically sortable UUIDv7. Ordering is guaranteed while
/// the system clock does not move backwards, matching Go's uuid.NewV7.
pub fn newV7(io: std.Io) NewError![22]u8 {
    return encodeFixed(try uuidV7(io));
}

pub fn uuidV4(io: std.Io) std.Io.RandomSecureError!Uuid {
    var uuid: Uuid = undefined;
    try io.randomSecure(&uuid);
    uuid[6] = (uuid[6] & 0x0f) | 0x40;
    uuid[8] = (uuid[8] & 0x3f) | 0x80;
    return uuid;
}

var v7_mutex: std.Io.Mutex = .init;
var v7_last_seconds: u64 = 0;
var v7_last_timestamp: u64 = 0;

pub fn uuidV7(io: std.Io) NewError!Uuid {
    const now = std.Io.Timestamp.now(io, .real);
    if (now.nanoseconds < 0) return error.TimestampOutOfRange;
    const nanoseconds: u96 = @intCast(now.nanoseconds);
    const seconds: u64 = @intCast(nanoseconds / std.time.ns_per_s);
    const nanos: u32 = @truncate(nanoseconds % std.time.ns_per_s);

    var timestamp: u64 = undefined;
    {
        v7_mutex.lockUncancelable(io);
        defer v7_mutex.unlock(io);
        timestamp = nextTimestamp60(v7_last_seconds, v7_last_timestamp, seconds, nanos) orelse
            return error.TimestampOutOfRange;
        v7_last_seconds = seconds;
        v7_last_timestamp = timestamp;
    }

    var tail: [8]u8 = undefined;
    try io.randomSecure(&tail);
    return buildV7(timestamp, tail);
}

/// Returns UUIDv5(namespace, name) as defined by RFC 9562. SHA-1 is used only
/// for wire compatibility with existing shortuuid implementations.
pub fn uuidV5(namespace: Uuid, name: []const u8) Uuid {
    var hasher = std.crypto.hash.Sha1.init(.{});
    hasher.update(&namespace);
    hasher.update(name);

    var digest: [std.crypto.hash.Sha1.digest_length]u8 = undefined;
    hasher.final(&digest);

    var uuid = digest[0..16].*;
    uuid[6] = (uuid[6] & 0x0f) | 0x50;
    uuid[8] = (uuid[8] & 0x3f) | 0x80;
    return uuid;
}

pub fn newV5(namespace: Uuid, name: []const u8) [22]u8 {
    return encodeFixed(uuidV5(namespace, name));
}

/// Guesses URL for http(s) prefixes (case-insensitive), DNS otherwise. An
/// empty name produces a random UUIDv4, matching upstream behavior.
pub fn newWithNamespace(io: std.Io, name: []const u8) NewError![22]u8 {
    if (name.len == 0) return new(io);
    const namespace = if (std.ascii.startsWithIgnoreCase(name, "https://") or
        std.ascii.startsWithIgnoreCase(name, "http://"))
        name_space_url
    else
        name_space_dns;
    return newV5(namespace, name);
}

/// Prepares an alphabet, generates a random UUIDv4, and returns an allocated
/// encoding. Prefer Encoder.init once when generating many IDs.
pub fn newWithAlphabet(
    io: std.Io,
    allocator: std.mem.Allocator,
    alphabet: []const u8,
) ![]u8 {
    var encoder = try Encoder.init(allocator, alphabet);
    defer encoder.deinit(allocator);
    const uuid = try uuidV4(io);
    return encoder.encodeAlloc(uuid, allocator);
}

pub fn newWithEncoder(
    io: std.Io,
    encoder: EncoderInterface,
    output: []u8,
) (std.Io.RandomSecureError || EncodeError)![]const u8 {
    return encoder.encode(try uuidV4(io), output);
}

fn encodeFixed(uuid: Uuid) [22]u8 {
    var output: [22]u8 = undefined;
    _ = encoder_mod.encode(uuid, &output) catch unreachable;
    return output;
}

/// Go's UUIDv7 implementation stores a 12-bit fraction of a millisecond in
/// rand_a. This pure helper makes the ordering rules deterministic to test.
fn nextTimestamp60(last_seconds: u64, last_timestamp: u64, seconds: u64, nanos: u32) ?u64 {
    const timestamp = timestamp60(seconds, nanos) orelse return null;
    if (last_seconds > seconds) return timestamp;
    if (timestamp <= last_timestamp) {
        return std.math.add(u64, last_timestamp, 1) catch return null;
    }
    return timestamp;
}

fn timestamp60(seconds: u64, nanos: u32) ?u64 {
    std.debug.assert(nanos < std.time.ns_per_s);
    const milliseconds_part = std.math.mul(u64, seconds, 1000) catch return null;
    const milliseconds = std.math.add(u64, milliseconds_part, nanos / std.time.ns_per_ms) catch return null;
    if (milliseconds > std.math.maxInt(u48)) return null;
    const sub_millisecond = nanos % std.time.ns_per_ms;
    return (milliseconds << 12) + (@as(u64, sub_millisecond) * 4096) / std.time.ns_per_ms;
}

fn buildV7(timestamp: u64, tail: [8]u8) Uuid {
    var uuid: Uuid = undefined;
    const high = ((timestamp << 4) & 0xffff_ffff_ffff_0000) |
        (timestamp & 0x0fff) |
        0x7000;
    std.mem.writeInt(u64, uuid[0..8], high, .big);
    uuid[8..16].* = tail;
    uuid[8] = (uuid[8] & 0x3f) | 0x80;
    return uuid;
}

test "UUIDv5 published value and base57 encoding" {
    const uuid = uuidV5(name_space_dns, "example.com");
    try std.testing.expectEqualStrings("cfbff0d1-9375-5685-968c-48ce8b15ae17", &format(uuid));
    try std.testing.expectEqualStrings("exu3DTbj2ncsn9tLdLWspw", &newV5(name_space_dns, "example.com"));
    try std.testing.expectEqual(@as(u4, 5), version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), variant(uuid));
}

test "UUIDv4 has version and variant bits" {
    const uuid = try uuidV4(std.testing.io);
    try std.testing.expectEqual(@as(u4, 4), version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), variant(uuid));
    const encoded = try newV4(std.testing.io);
    const decoded = try decode(&encoded);
    try std.testing.expect(!std.mem.eql(u8, &decoded, &nil));
}

test "UUIDv7 has version, variant, and timestamp bits" {
    const uuid = try uuidV7(std.testing.io);
    try std.testing.expectEqual(@as(u4, 7), version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), variant(uuid));
    const milliseconds = timestampMsV7(uuid) orelse return error.TestUnexpectedResult;
    try std.testing.expect(milliseconds > 0);
}

test "UUIDv7 is strictly sortable across 1000 generations" {
    var previous: [22]u8 = undefined;
    for (0..1000) |index| {
        const current = try newV7(std.testing.io);
        if (index != 0) try std.testing.expect(std.mem.order(u8, &current, &previous) == .gt);
        previous = current;
    }
}

test "v7 timestamp advances within one tick and handles clock rollback" {
    const seconds: u64 = 1_700_000_000;
    const nanos: u32 = 123_456_789;
    const first = timestamp60(seconds, nanos).?;
    const second = nextTimestamp60(seconds, first, seconds, nanos).?;
    try std.testing.expectEqual(first + 1, second);
    const rolled_back = nextTimestamp60(seconds, second, seconds - 1, 999_999_999).?;
    try std.testing.expect(rolled_back < second);
    try std.testing.expectEqual(@as(?u64, null), timestamp60(@as(u64, std.math.maxInt(u48)) / 1000 + 1, 0));
}

test "v7 builder inserts version and variant bits" {
    const uuid = buildV7(0x0123_4567_89ab, .{ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff });
    try std.testing.expectEqual(@as(u4, 7), version(uuid));
    try std.testing.expectEqual(@as(u2, 0b10), variant(uuid));
    try std.testing.expectEqualStrings("00001234-5678-79ab-bfff-ffffffffffff", &format(uuid));
}

test "namespace guessing matches upstream case-insensitive URL handling" {
    const expected = "jSz34Z6QzADzy93ywucXMv";
    const url_id = try newWithNamespace(std.testing.io, "Https://www.example.com/");
    try std.testing.expectEqualStrings(expected, &url_id);
    const dns_id = try newWithNamespace(std.testing.io, "example.com/");
    try std.testing.expectEqualStrings("kueUMiGUbGccYhpZK8Czat", &dns_id);
}

test {
    std.testing.refAllDecls(@This());
}
