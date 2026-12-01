// Port of su.c. Requires Linux libc and the original deployment's privileges.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (std.c.setresuid(0, 0, 0) != 0) return error.SetUIDFailed;
    if (std.c.setresgid(0, 0, 0) != 0) return error.SetGIDFailed;
    var groups: [groups_max]std.c.gid_t = undefined;
    const count = getgroups(groups.len, &groups);
    if (count < 0) return error.GetGroupsFailed;
    const extended = try appendRootGroup(&groups, @intCast(count));
    if (setgroups(extended.len, extended.ptr) != 0) return error.SetGroupsFailed;
    if (args.len < 2) {
        try std.Io.File.stdout().writeStreamingAll(init.io, "usage: su [program] [args...]\n");
        return;
    }
    if (args.len - 1 > arguments_max) return error.TooManyArguments;
    var arguments: [arguments_max + 1:null]?[*:0]const u8 = @splat(null);
    for (args[1..], 0..) |arg, index| arguments[index] = arg;
    if (execvp(args[1], &arguments) != -1) unreachable;
    return error.ExecFailed;
}

const groups_max = 128;
const arguments_max = 4096;

extern "c" fn getgroups(count: c_int, groups: [*]std.c.gid_t) c_int;
extern "c" fn setgroups(count: usize, groups: [*]const std.c.gid_t) c_int;
extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;

fn appendRootGroup(groups: *[groups_max]std.c.gid_t, count: usize) ![]const std.c.gid_t {
    // The C version passes one uninitialized group. Make the intended root group explicit.
    if (count >= groups.len) return error.TooManyGroups;
    groups[count] = 0;
    return groups[0 .. count + 1];
}

// Check only pure group preparation, with no credential or process operations.
test "append root supplementary group with a checked capacity" {
    var groups: [groups_max]std.c.gid_t = @splat(123);
    const first = try appendRootGroup(&groups, 0);
    try std.testing.expectEqualSlices(std.c.gid_t, &.{0}, first);
    groups[0] = 42;
    const last = try appendRootGroup(&groups, groups_max - 1);
    try std.testing.expectEqual(@as(usize, groups_max), last.len);
    try std.testing.expectEqual(@as(std.c.gid_t, 42), last[0]);
    try std.testing.expectEqual(@as(std.c.gid_t, 0), last[last.len - 1]);
    try std.testing.expectError(error.TooManyGroups, appendRootGroup(&groups, groups_max));
}
