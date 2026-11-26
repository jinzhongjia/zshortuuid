//! Small, allocation-free 128-bit integer helpers used by base-N conversion.
//! Keeping these operations local avoids a general-purpose big-integer
//! dependency in the encoding and decoding hot paths.

const std = @import("std");
const builtin = @import("builtin");

pub const U128 = struct {
    hi: u64,
    lo: u64,

    pub const zero = U128{ .hi = 0, .lo = 0 };
    pub const one = U128{ .hi = 0, .lo = 1 };
    pub const max = U128{ .hi = std.math.maxInt(u64), .lo = std.math.maxInt(u64) };

    pub fn fromBytes(bytes: *const [16]u8) U128 {
        return .{
            .hi = readU64Be(bytes[0..8]),
            .lo = readU64Be(bytes[8..16]),
        };
    }

    pub fn toBytes(self: U128, bytes: *[16]u8) void {
        writeU64Be(bytes[0..8], self.hi);
        writeU64Be(bytes[8..16], self.lo);
    }

    pub fn eql(self: U128, other: U128) bool {
        return self.hi == other.hi and self.lo == other.lo;
    }

    pub fn isZero(self: U128) bool {
        return self.hi == 0 and self.lo == 0;
    }

    /// Divides a 128-bit value by a non-zero 64-bit value. The quotient fits
    /// in 128 bits. LLVM lowers this to the target's wide-division sequence.
    pub fn quoRem64(self: U128, divisor: u64) QuoRem {
        std.debug.assert(divisor != 0);
        if (comptime builtin.cpu.arch == .x86_64) {
            // Match Go's math/bits.Div64: one ordinary 64-bit division for
            // the high limb, then one hardware divq for the combined
            // remainder/low limb. Zig's generic u128 division calls
            // __udivti3, which is substantially slower in this hot path.
            const quotient_hi = self.hi / divisor;
            const remainder_hi = self.hi - quotient_hi * divisor;
            var quotient_lo: u64 = undefined;
            var remainder: u64 = undefined;
            asm volatile ("divq %[divisor]"
                : [quotient_lo] "={rax}" (quotient_lo),
                  [remainder] "={rdx}" (remainder),
                : [divisor] "r" (divisor),
                  [low] "{rax}" (self.lo),
                  [high] "{rdx}" (remainder_hi),
                : .{ .cc = true });
            return .{
                .quotient = .{ .hi = quotient_hi, .lo = quotient_lo },
                .remainder = remainder,
            };
        }

        const dividend = self.toNative();
        const quotient = @divTrunc(dividend, @as(u128, divisor));
        const remainder = dividend - quotient * @as(u128, divisor);
        return .{
            .quotient = .{
                .hi = @truncate(quotient >> 64),
                .lo = @truncate(quotient),
            },
            .remainder = @truncate(remainder),
        };
    }

    /// Multiplies by a 64-bit value and reports whether the mathematical
    /// result exceeds 128 bits.
    pub fn mul64(self: U128, multiplier: u64) MulResult {
        const result = @mulWithOverflow(self.toNative(), @as(u128, multiplier));
        return .{
            .value = .{
                .hi = @truncate(result[0] >> 64),
                .lo = @truncate(result[0]),
            },
            .overflow = result[1] != 0,
        };
    }

    /// Computes self * multiplier + addend, rejecting 128-bit overflow.
    pub fn mulAdd64(self: U128, multiplier: u64, addend: u64) ?U128 {
        const product = self.mul64(multiplier);
        if (product.overflow) return null;

        const sum = @addWithOverflow(product.value.lo, addend);
        // A carry out of the low word is expected and propagates into hi; it
        // is not a 128-bit overflow by itself.
        const hi = @addWithOverflow(product.value.hi, @intFromBool(sum[1] != 0));
        if (hi[1] != 0) return null;
        return .{ .hi = hi[0], .lo = sum[0] };
    }

    pub fn mulAddDigits(self: U128, base: u64, group: u64, digits: usize) ?U128 {
        var power: u64 = 1;
        var i: usize = 0;
        while (i < digits) : (i += 1) {
            const result = @mulWithOverflow(power, base);
            if (result[1] != 0) return null;
            power = result[0];
        }
        return self.mulAdd64(power, group);
    }

    fn toNative(self: U128) u128 {
        return (@as(u128, self.hi) << 64) | self.lo;
    }

    pub const QuoRem = struct {
        quotient: U128,
        remainder: u64,
    };

    pub const MulResult = struct {
        value: U128,
        overflow: bool,
    };
};

fn readU64Be(bytes: *const [8]u8) u64 {
    var value: u64 = 0;
    for (bytes) |byte| value = (value << 8) | byte;
    return value;
}

fn writeU64Be(bytes: *[8]u8, initial_value: u64) void {
    var value = initial_value;
    var i = bytes.len;
    while (i > 0) {
        i -= 1;
        bytes[i] = @truncate(value);
        value >>= 8;
    }
}

test "mulAdd64 propagates a low-word carry without overflowing" {
    const value = U128{ .hi = 0, .lo = 5_677_668_228_288_566 };
    const result = value.mulAdd64(3249, 682).?;
    try std.testing.expectEqual(@as(u64, 1), result.hi);
    try std.testing.expectEqual(@as(u64, 0), result.lo);
}

test "mulAdd64 rejects true 128-bit overflow" {
    try std.testing.expectEqual(@as(?U128, null), U128.max.mulAdd64(2, 0));
    try std.testing.expectEqual(@as(?U128, null), U128.max.mulAdd64(1, 1));
}

test "byte conversion is big-endian" {
    const bytes = [16]u8{
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
    };
    const value = U128.fromBytes(&bytes);
    try std.testing.expectEqual(@as(u64, 0x0011223344556677), value.hi);
    try std.testing.expectEqual(@as(u64, 0x8899aabbccddeeff), value.lo);
    var output: [16]u8 = undefined;
    value.toBytes(&output);
    try std.testing.expectEqual(bytes, output);
}

test "quoRem64 matches native 128-bit division" {
    const dividend: u128 = 0xfedc_ba98_7654_3210_0123_4567_89ab_cdef;
    const value = U128{ .hi = @truncate(dividend >> 64), .lo = @truncate(dividend) };
    for ([_]u64{ 1, 2, 57, 362033331456891249, std.math.maxInt(u64) }) |divisor| {
        const result = value.quoRem64(divisor);
        const quotient = dividend / divisor;
        try std.testing.expectEqual(@as(u64, @truncate(quotient >> 64)), result.quotient.hi);
        try std.testing.expectEqual(@as(u64, @truncate(quotient)), result.quotient.lo);
        try std.testing.expectEqual(@as(u64, @truncate(dividend % divisor)), result.remainder);
    }
}
