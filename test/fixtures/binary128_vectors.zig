// Generates the reference vectors in binary128_vectors.txt, using Zig's f128.
//
//     zig run binary128_vectors.zig 2> binary128_vectors.txt
//
// Output goes to stderr, which std.debug.print writes to across Zig versions.
//
// A "D" line widens a double to a quadruple:   D <f64 bits> <f128 bits>
// A "Q" line narrows a quadruple to a double:  Q <f128 bits> <f64 bits>
//
// Narrowing rounds to nearest, ties to even, which is the default mode. The
// doubles on D lines are all finite, because the infinities and the NaNs
// cross as atoms rather than as bit patterns.

const std = @import("std");

const mantissa_mask: u128 = (@as(u128, 1) << 112) - 1;

var state: u64 = 0x2545F4914F6CDD1D;

fn next() u64 {
    state = state *% 6364136223846793005 +% 1442695040888963407;
    var x = state;
    x ^= x >> 33;
    x *%= 0xff51afd7ed558ccd;
    x ^= x >> 33;
    return x;
}

fn emitDouble(bits: u64) void {
    const value: f64 = @bitCast(bits);
    const widened: f128 = @floatCast(value);
    std.debug.print("D {x:0>16} {x:0>32}\n", .{ bits, @as(u128, @bitCast(widened)) });
}

fn emitQuadruple(bits: u128) void {
    const value: f128 = @bitCast(bits);
    const narrowed: f64 = @floatCast(value);
    std.debug.print("Q {x:0>32} {x:0>16}\n", .{ bits, @as(u64, @bitCast(narrowed)) });
}

fn pattern(sign: u128, exponent: u128, mantissa: u128) u128 {
    return (sign << 127) | (exponent << 112) | (mantissa & mantissa_mask);
}

pub fn main() void {
    std.debug.print("# Reference vectors from Zig's f128. Regenerate with binary128_vectors.zig.\n", .{});

    // Zeroes, powers of two, the range limits, and the precision limits.
    const doubles = [_]u64{
        0x0000000000000000, // 0.0
        0x8000000000000000, // -0.0
        0x3FF0000000000000, // 1.0
        0xBFF0000000000000, // -1.0
        0x4000000000000000, // 2.0
        0x3FE0000000000000, // 0.5
        0x3FB999999999999A, // 0.1
        0x4330000000000000, // 2^52
        0x4340000000000000, // 2^53
        0x7FEFFFFFFFFFFFFF, // the largest normal
        0x0010000000000000, // the smallest normal
        0x000FFFFFFFFFFFFF, // the largest subnormal
        0x0000000000000001, // the smallest subnormal
        0x8000000000000001, // and its negative
        0x0008000000000000, // a subnormal with a leading bit halfway up
        0x0000000000000003, // a subnormal with two bits
    };

    for (doubles) |bits| emitDouble(bits);

    var drawn: usize = 0;
    while (drawn < 800) : (drawn += 1) {
        const bits = next();
        // The infinities and the NaNs have no double term in Elixir.
        if ((bits >> 52) & 0x7FF == 0x7FF) continue;
        emitDouble(bits);
    }

    // Exponents around every boundary the narrowing crosses: the quadruple
    // subnormals, the smallest double, the subnormal to normal step, one, the
    // largest double, and the all ones the infinities and the NaNs use.
    const exponents = [_]u128{
        0,          1,     15_307, 15_308, 15_309, 15_310, 15_311,
        15_359,     15_360, 15_361, 16_382, 16_383, 16_384, 17_405,
        17_406,     17_407, 20_000, 32_765, 32_766, 32_767,
    };

    // Mantissas around the point where the dropped bits tip a tie.
    const mantissas = [_]u128{
        0,
        1,
        2,
        (@as(u128, 1) << 59) - 1,
        @as(u128, 1) << 59,
        (@as(u128, 1) << 59) + 1,
        (@as(u128, 1) << 60) - 1,
        @as(u128, 1) << 60,
        (@as(u128, 1) << 60) + 1,
        (@as(u128, 1) << 111),
        mantissa_mask - 1,
        mantissa_mask,
    };

    for (exponents) |exponent| {
        for (mantissas) |mantissa| {
            emitQuadruple(pattern(0, exponent, mantissa));
            emitQuadruple(pattern(1, exponent, mantissa));
        }
    }

    // Random mantissas across the band of exponents a double can reach, plus
    // a margin on either side for the overflows and the underflows.
    drawn = 0;
    while (drawn < 1200) : (drawn += 1) {
        const mantissa = (@as(u128, next()) << 64) | next();
        const exponent = 15_280 + (next() % 2160);
        emitQuadruple(pattern(next() & 1, exponent, mantissa));
    }

    // Random patterns, which land mostly in the exponents no double reaches.
    drawn = 0;
    while (drawn < 300) : (drawn += 1) {
        const bits = (@as(u128, next()) << 64) | next();
        emitQuadruple(bits);
    }
}
