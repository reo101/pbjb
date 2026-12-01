// Port of ntlmhash.c. See md4.zig for the compression implementation.
const std = @import("std");
const md4 = @import("md4.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        try std.Io.File.stderr().writeStreamingAll(init.io, "usage: ntlmhash [password]\n");
        return error.MissingPassword;
    }
    const digest = try ntHash(args[1]);
    const hex = std.fmt.bytesToHex(digest, .upper);
    // The original emits exactly 32 uppercase hexadecimal bytes, without a newline.
    try std.Io.File.stdout().writeStreamingAll(init.io, &hex);
}

pub const password_bytes_max = md4.input_bytes_max / 2;

pub fn ntHash(password: []const u8) ![16]u8 {
    if (password.len > password_bytes_max) return error.PasswordTooLong;
    // At most one UTF-16 code unit is needed per UTF-8 byte, including surrogate pairs.
    var utf16le: [password_bytes_max]u16 = undefined;
    const count = try std.unicode.utf8ToUtf16Le(&utf16le, password);
    return md4.hash(std.mem.sliceAsBytes(utf16le[0..count]));
}

// Known NT hashes and UTF-16LE reference vectors check ASCII, BMP and surrogate pairs.
test "NT hash UTF-16LE vectors" {
    const vectors = .{
        .{ "", "31D6CFE0D16AE931B73C59D7E0C089C0" },
        .{ "password", "8846F7EAEE8FB117AD06BDD830B7586C" },
        .{ "pässwörd", "0553152250AC01ADB4213CB9938663E4" },
    };
    inline for (vectors) |vector| {
        const digest = try ntHash(vector[0]);
        const hex = std.fmt.bytesToHex(digest, .upper);
        try std.testing.expectEqualStrings(vector[1], &hex);
    }
    // A supplementary-plane code point must encode as two UTF-16LE code units.
    const surrogate_bytes = [_]u8{ 0x3d, 0xd8, 0x00, 0xde };
    try std.testing.expectEqual(try md4.hash(&surrogate_bytes), try ntHash("😀"));
}

// Reject malformed UTF-8 and exercise both sides of the explicit input bound.
test "NT hash bounds and encoding errors" {
    try std.testing.expectError(error.InvalidUtf8, ntHash("\xff"));
    try std.testing.expectError(error.InvalidUtf8, ntHash("\xed\xa0\x80"));
    const maximum: [password_bytes_max]u8 = @splat('a');
    const digest = try ntHash(&maximum);
    const utf16_bytes: [password_bytes_max * 2]u8 = blk: {
        var bytes: [password_bytes_max * 2]u8 = undefined;
        for (0..password_bytes_max) |index| {
            bytes[index * 2] = 'a';
            bytes[index * 2 + 1] = 0;
        }
        break :blk bytes;
    };
    try std.testing.expectEqual(try md4.hash(&utf16_bytes), digest);
    const oversized: [password_bytes_max + 1]u8 = @splat('a');
    try std.testing.expectError(error.PasswordTooLong, ntHash(&oversized));
}
