const std = @import("std");
const shortuuid = @import("zshortuuid");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.arena.allocator();
    const uuid = try shortuuid.parse("64d1355f-d052-4bd9-83f4-39b93fb1c01f");
    const iterations = 1_000_000;

    var encode_context = EncodeContext{ .uuid = uuid };
    benchmark("base57 encode", iterations, io, &encode_context, encodeBase57);

    var decode_context = DecodeContext{};
    benchmark("base57 decode", iterations, io, &decode_context, decodeBase57);

    var hex = try shortuuid.Encoder.init(allocator, "0123456789abcdef");
    defer hex.deinit(allocator);
    var hex_context = CustomEncodeContext{ .uuid = uuid, .encoder = &hex };
    benchmark("base16 encode", iterations, io, &hex_context, encodeCustom);

    var unicode = try shortuuid.Encoder.init(allocator, "うえおなにぬねのウエオナニヌネノ");
    defer unicode.deinit(allocator);
    var unicode_context = CustomEncodeContext{ .uuid = uuid, .encoder = &unicode };
    benchmark("UTF-8 alphabet encode", iterations, io, &unicode_context, encodeCustom);

    var v4_context = V4Context{ .io = io };
    benchmark("UUIDv4 + base57", 100_000, io, &v4_context, newV4);

    var v7_context = V7Context{ .io = io };
    benchmark("UUIDv7 + base57", 100_000, io, &v7_context, newV7);

    var v5_context = V5Context{};
    benchmark("UUIDv5 + base57", iterations, io, &v5_context, newV5);
}

const EncodeContext = struct {
    uuid: shortuuid.Uuid,
    output: [22]u8 = undefined,
    checksum: u8 = 0,
};

const DecodeContext = struct {
    input: [22]u8 = "KwSysDpxcBU9FNhGkn2dCf".*,
    checksum: u8 = 0,
};

const CustomEncodeContext = struct {
    uuid: shortuuid.Uuid,
    encoder: *const shortuuid.Encoder,
    output: [512]u8 = undefined,
    checksum: u8 = 0,
};

const V4Context = struct { io: std.Io, checksum: u8 = 0 };
const V7Context = struct { io: std.Io, checksum: u8 = 0 };
const V5Context = struct { checksum: u8 = 0 };

fn encodeBase57(context: *EncodeContext) void {
    std.mem.doNotOptimizeAway(&context.uuid);
    const output = shortuuid.encode(context.uuid, &context.output) catch unreachable;
    context.checksum +%= output[0];
}

fn decodeBase57(context: *DecodeContext) void {
    std.mem.doNotOptimizeAway(&context.input);
    const uuid = shortuuid.decode(&context.input) catch unreachable;
    context.checksum +%= uuid[15];
}

fn encodeCustom(context: *CustomEncodeContext) void {
    std.mem.doNotOptimizeAway(&context.uuid);
    const output = context.encoder.encode(context.uuid, &context.output) catch unreachable;
    context.checksum +%= output[0];
}

fn newV4(context: *V4Context) void {
    const output = shortuuid.newV4(context.io) catch unreachable;
    context.checksum +%= output[0];
}

fn newV7(context: *V7Context) void {
    const output = shortuuid.newV7(context.io) catch unreachable;
    context.checksum +%= output[0];
}

fn newV5(context: *V5Context) void {
    const output = shortuuid.newV5(shortuuid.name_space_dns, "example.com");
    context.checksum +%= output[0];
}

fn benchmark(
    comptime name: []const u8,
    iterations: usize,
    io: std.Io,
    context: anytype,
    comptime operation: fn (@TypeOf(context)) void,
) void {
    const start = std.Io.Timestamp.now(io, .awake);
    for (0..iterations) |_| {
        @call(.always_inline, operation, .{context});
    }
    const end = std.Io.Timestamp.now(io, .awake);
    std.mem.doNotOptimizeAway(context.checksum);
    const elapsed: i96 = start.durationTo(end).nanoseconds;
    const ns_per_op: f128 = @as(f128, @floatFromInt(elapsed)) / @as(f128, @floatFromInt(iterations));
    std.debug.print("{s}: {d:.2} ns/op ({d} iterations)\n", .{ name, ns_per_op, iterations });
}
