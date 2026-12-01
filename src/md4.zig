// MD4 compression ported from ntlmhash.c, with RFC 1320 multi-block padding.
// The original file contains no license notice. No third-party implementation is copied.
// Zig 0.17.1 does not provide std.crypto.hash.Md4.
const std = @import("std");

pub const input_bytes_max = 8192;

pub fn hash(input: []const u8) error{InputTooLong}![16]u8 {
    if (input.len > input_bytes_max) return error.InputTooLong;
    var state = [4]u32{ 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476 };
    const block_count = input.len / 64;
    for (0..block_count) |index| {
        compress(&state, input[index * 64 ..][0..64]);
    }
    var tail: [128]u8 = @splat(0);
    const remainder = input.len % 64;
    @memcpy(tail[0..remainder], input[block_count * 64 ..]);
    tail[remainder] = 0x80;
    const tail_size: usize = if (remainder < 56) 64 else 128;
    std.mem.writeInt(u64, tail[tail_size - 8 ..][0..8], @as(u64, input.len) * 8, .little);
    compress(&state, tail[0..64]);
    if (tail_size == 128) compress(&state, tail[64..128]);
    var digest: [16]u8 = undefined;
    for (state, 0..) |word, index| {
        std.mem.writeInt(u32, digest[index * 4 ..][0..4], word, .little);
    }
    return digest;
}

fn compress(state: *[4]u32, block: *const [64]u8) void {
    var words: [16]u32 = undefined;
    for (&words, 0..) |*word, index| {
        word.* = std.mem.readInt(u32, block[index * 4 ..][0..4], .little);
    }
    var a = state[0];
    var b = state[1];
    var c = state[2];
    var d = state[3];
    const shifts = [3][4]u5{ .{ 3, 7, 11, 19 }, .{ 3, 5, 9, 13 }, .{ 3, 9, 11, 15 } };
    const round_three = [16]u8{ 0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15 };
    for (0..3) |round| {
        for (0..16) |step| {
            const function = switch (round) {
                0 => d ^ (b & (c ^ d)),
                1 => (b & (c | d)) | (c & d),
                2 => b ^ c ^ d,
                else => unreachable,
            };
            const index = switch (round) {
                0 => step,
                1 => (step % 4) * 4 + step / 4,
                2 => round_three[step],
                else => unreachable,
            };
            const constant: u32 = switch (round) {
                0 => 0,
                1 => 0x5a827999,
                2 => 0x6ed9eba1,
                else => unreachable,
            };
            const next = std.math.rotl(
                u32,
                a +% function +% words[index] +% constant,
                shifts[round][step % 4],
            );
            a = d;
            d = c;
            c = b;
            b = next;
        }
    }
    state[0] +%= a;
    state[1] +%= b;
    state[2] +%= c;
    state[3] +%= d;
}

// RFC 1320 vectors cover short input and more than one compression block.
test "MD4 RFC 1320 vectors" {
    const vectors = .{
        .{ "", "31d6cfe0d16ae931b73c59d7e0c089c0" },
        .{ "a", "bde52cb31de33e46245e05fbdbd6fb24" },
        .{ "abc", "a448017aaf21d8525fc10ae87aa6729d" },
        .{ "abcdefghijklmnopqrstuvwxyz", "d79e1c308aa5bbcdeea8ed63df412da9" },
        .{
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789",
            "043f8582f241db351ce627e153e7f0e4",
        },
        .{
            "12345678901234567890123456789012345678901234567890123456789012345678901234567890",
            "e33b4ddc9c38f2199c3e7b164fcc0536",
        },
    };
    inline for (vectors) |vector| {
        const digest = try hash(vector[0]);
        const hex = std.fmt.bytesToHex(digest, .lower);
        try std.testing.expectEqualStrings(vector[1], &hex);
    }
    const oversized: [input_bytes_max + 1]u8 = @splat(0);
    try std.testing.expectError(error.InputTooLong, hash(&oversized));
}
