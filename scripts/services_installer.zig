const std = @import("std");
const installer = @import("installer.zig");

pub fn main(init: std.process.Init) !void {
    try installer.main(init, .services);
}

test {
    _ = installer;
}
