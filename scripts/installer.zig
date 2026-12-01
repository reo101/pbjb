const std = @import("std");
const Io = std.Io;
const Dir = Io.Dir;
const Allocator = std.mem.Allocator;

pub const Kind = enum { jailbreak, services };
const Mode = enum { plan, install, uninstall };
const Options = struct {
    mode: Mode,
    root: []const u8,
    payload: ?[]const u8 = null,
    confirm: bool = false,
};
const path_size_max = 1024;
const entries_max = 4096;
const file_size_max = 128 * 1024 * 1024;
const settings_path = "mnt/ext1/system/config/settings/settings.json";
const rootsettings_path = "mnt/ext1/system/config/settings/rootsettings.json";
const settings_backup = settings_path ++ ".pbjb-old";
const rootsettings_backup = rootsettings_path ++ ".pbjb-old";
const manifest_path = "mnt/secure/.pbjb-services-manifest";
const config_backup = "mnt/secure/.pbjb-config-backup/";
const Entry = struct { path: []const u8, kind: Io.File.Kind, link: ?[]const u8 = null };

pub fn main(init: std.process.Init, kind: Kind) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len == 2 and std.mem.eql(u8, args[1], "--help")) {
        try Io.File.stdout().writeStreamingAll(init.io, usage);
        return;
    }
    const options = parse(args[1..]) catch |err| {
        try Io.File.stderr().writeStreamingAll(init.io, usage);
        return err;
    };
    try run(init.io, arena, kind, options);
}

const usage =
    \\Usage: INSTALLER plan|install|uninstall --root ABSOLUTE_DIR [--payload DIR] [--confirm]
    \\Operate on an existing, offline root tree. Never use a running device root.
    \\Install requires an unpacked payload directory. Mutations require --confirm.
    \\Plan prints actions without writing. No external programs are executed.
    \\Jailbreak install prepares non-setuid payload files only. Activation is manual.
    \\
;

fn parse(args: []const []const u8) !Options {
    if (args.len == 0 or args.len > 8) return error.InvalidArguments;
    var result: Options = .{
        .mode = std.meta.stringToEnum(Mode, args[0]) orelse return error.InvalidMode,
        .root = "",
    };
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, "--confirm")) {
            if (result.confirm) return error.DuplicateArgument;
            result.confirm = true;
        } else if (std.mem.eql(u8, arg, "--root") or std.mem.eql(u8, arg, "--payload")) {
            index += 1;
            if (index == args.len) return error.MissingValue;
            if (std.mem.eql(u8, arg, "--root")) {
                if (result.root.len != 0) return error.DuplicateArgument;
                result.root = args[index];
            } else {
                if (result.payload != null) return error.DuplicateArgument;
                result.payload = args[index];
            }
        } else return error.InvalidArguments;
    }
    try validateRoot(result.root);
    if (result.mode == .install and result.payload == null) return error.PayloadRequired;
    if (result.mode != .plan and !result.confirm) return error.ConfirmationRequired;
    if (result.mode == .uninstall and result.payload != null) return error.UnexpectedPayload;
    return result;
}

fn validateRoot(path: []const u8) !void {
    if (!std.fs.path.isAbsolute(path)) return error.AbsoluteRootRequired;
    if (path.len < 2) return error.LiveRootRefused;
    try validateRelative(path[1..]);
    const protected = [_][]const u8{ "mnt", "dev", "proc", "sys", "etc", "usr", "bin", "sbin" };
    for (protected) |prefix| {
        const first = std.mem.sliceTo(path[1..], '/');
        if (std.mem.eql(u8, first, prefix)) return error.ProtectedRootRefused;
    }
}

fn validateRelative(path: []const u8) !void {
    if (path.len == 0 or path.len > path_size_max) return error.InvalidPath;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) {
            return error.InvalidPath;
        }
        for (part) |byte| {
            if (byte < 32 or byte == 127 or byte == '\\') return error.InvalidPath;
        }
    }
}

// Limit the service manifest to the payload's owned roots. In particular, never own su.
fn validateServicePath(path: []const u8) !void {
    try validateRelative(path);
    const first = std.mem.sliceTo(path, '/');
    const allowed = [_][]const u8{ "bin", "etc", "lib", "runonce", ".config" };
    for (allowed) |name| {
        if (std.mem.eql(u8, first, name)) return;
    }
    if (std.mem.eql(u8, path, ".ssh")) return;
    if (std.mem.eql(u8, path, ".profile")) return;
    return error.ReservedPayloadPath;
}

// Open one component at a time so an intermediate symlink cannot escape the root.
fn openPath(io: Io, base: Dir, path: []const u8, create: bool) !Dir {
    try validateRelative(path);
    var current = try base.openDir(io, ".", .{ .follow_symlinks = false });
    errdefer current.close(io);
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (create) {
            current.createDir(io, part, .fromMode(0o755)) catch |err| switch (err) {
                error.PathAlreadyExists => {},
                else => return err,
            };
        }
        const next = try current.openDir(io, part, .{
            .follow_symlinks = false,
            .iterate = true,
        });
        current.close(io);
        current = next;
    }
    return current;
}

fn openAbsolute(io: Io, path: []const u8) !Dir {
    if (!std.fs.path.isAbsolute(path)) return error.AbsolutePathRequired;
    if (path.len <= 1) return error.LiveRootRefused;
    var slash = try Dir.openDirAbsolute(io, "/", .{ .follow_symlinks = false });
    defer slash.close(io);
    return openPath(io, slash, path[1..], false);
}

const Parent = struct {
    dir: Dir,
    name: []const u8,
    fn close(self: Parent, io: Io) void {
        self.dir.close(io);
    }
};

fn parent(io: Io, root: Dir, path: []const u8, create: bool) !Parent {
    try validateRelative(path);
    const dirname = std.fs.path.dirname(path) orelse ".";
    const directory = if (std.mem.eql(u8, dirname, "."))
        try root.openDir(io, ".", .{ .follow_symlinks = false })
    else
        try openPath(io, root, dirname, create);
    return .{ .dir = directory, .name = std.fs.path.basename(path) };
}

fn kindAt(io: Io, root: Dir, path: []const u8) !?Io.File.Kind {
    const location = parent(io, root, path, false) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer location.close(io);
    const stat = location.dir.statFile(io, location.name, .{ .follow_symlinks = false }) catch |err|
        switch (err) {
            error.FileNotFound => return null,
            else => return err,
        };
    return stat.kind;
}

fn read(io: Io, arena: Allocator, root: Dir, path: []const u8) !?[]const u8 {
    const kind = try kindAt(io, root, path) orelse return null;
    if (kind != .file) return error.RegularFileRequired;
    const location = try parent(io, root, path, false);
    defer location.close(io);
    var file = try location.dir.openFile(io, location.name, .{ .follow_symlinks = false });
    defer file.close(io);
    var reader = file.reader(io, &.{});
    return try reader.interface.allocRemaining(arena, .limited(file_size_max));
}

fn write(io: Io, root: Dir, options: struct { path: []const u8, data: []const u8 }) !void {
    const location = try parent(io, root, options.path, true);
    defer location.close(io);
    var atomic = try location.dir.createFileAtomic(io, location.name, .{
        .permissions = .fromMode(0o600),
        .replace = true,
    });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, options.data);
    try atomic.replace(io);
}

fn remove(io: Io, root: Dir, path: []const u8) !void {
    const location = parent(io, root, path, false) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer location.close(io);
    location.dir.deleteFile(io, location.name) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
}

fn run(io: Io, arena: Allocator, kind: Kind, options: Options) !void {
    try validateRoot(options.root);
    if (options.mode == .plan) {
        const text = switch (kind) {
            .services => "Plan: copy unpacked service payload into ROOT/mnt/secure; preserve " ++
                "firewall, *passwd and *.conf; back up settings.json; generate settings UI.\n" ++
                "Uninstall keeps configs and restores settings from .pbjb-old backups.\n",
            .jailbreak => "Plan: stage ROOT/var/tmp/pbjb-jailbreak/{su,jailbreak}; mode 0755.\n" ++
                "Uninstall removes those staged files only. No live root installation.\n",
        };
        try Io.File.stdout().writeStreamingAll(io, text);
        return;
    }
    if (!options.confirm) return error.ConfirmationRequired;
    var root = try openAbsolute(io, options.root);
    defer root.close(io);
    if (options.mode == .uninstall) {
        switch (kind) {
            .services => try uninstallServices(io, arena, root),
            .jailbreak => {
                try remove(io, root, "var/tmp/pbjb-jailbreak/su");
                try remove(io, root, "var/tmp/pbjb-jailbreak/jailbreak");
            },
        }
        return;
    }
    const payload_path = options.payload orelse return error.PayloadRequired;
    // Resolve only the caller's lexical relative path. Every actual open is no-follow.
    const absolute = if (std.fs.path.isAbsolute(payload_path)) payload_path else blk: {
        const cwd = try Dir.cwd().realPathFileAlloc(io, ".", arena);
        break :blk try arena.print("{s}/{s}", .{ cwd, payload_path });
    };
    var payload = try openAbsolute(io, absolute);
    defer payload.close(io);
    switch (kind) {
        .services => try installServices(io, arena, .{ .root = root, .payload = payload }),
        .jailbreak => try installJailbreak(io, arena, .{ .root = root, .payload = payload }),
    }
}

const Trees = struct { root: Dir, payload: Dir };

fn copy(io: Io, trees: Trees, options: struct {
    source: []const u8,
    target: []const u8,
    executable: bool = false,
}) !void {
    const source = try parent(io, trees.payload, options.source, false);
    defer source.close(io);
    const stat = try source.dir.statFile(io, source.name, .{ .follow_symlinks = false });
    if (stat.kind != .file) return error.RegularFileRequired;
    if (stat.size > file_size_max) return error.FileTooLarge;
    const target = try parent(io, trees.root, options.target, true);
    defer target.close(io);
    try source.dir.copyFile(source.name, target.dir, target.name, io, .{
        .permissions = .fromMode(
            if (options.executable) 0o755 else stat.permissions.toMode() & 0o777,
        ),
        .replace = true,
    });
}

fn installJailbreak(io: Io, arena: Allocator, trees: Trees) !void {
    const names = [_][]const u8{ "su", "jailbreak" };
    // Validate both files before the first write. The exploit is data, never a command.
    for (names) |name| {
        if (try kindAt(io, trees.payload, name) != .file) return error.PayloadIncomplete;
    }
    for (names) |name| {
        try copy(io, trees, .{
            .source = name,
            .target = try arena.print("var/tmp/pbjb-jailbreak/{s}", .{name}),
            .executable = true,
        });
    }
}

fn scan(io: Io, arena: Allocator, payload: Dir) ![]Entry {
    var entries: std.ArrayList(Entry) = .empty;
    var walker = try payload.walk(arena);
    defer walker.deinit();
    for (0..entries_max) |_| {
        const entry = try walker.next(io) orelse return entries.toOwnedSlice(arena);
        if (entry.depth() > 16) return error.PayloadTooDeep;
        try validateServicePath(entry.path);
        const path = try arena.dupe(u8, entry.path);
        var link: ?[]const u8 = null;
        switch (entry.kind) {
            .file => {
                const stat = try entry.dir.statFile(io, entry.basename, .{
                    .follow_symlinks = false,
                });
                if (stat.size > file_size_max) return error.FileTooLarge;
            },
            .directory => {},
            .sym_link => {
                var buffer: [path_size_max]u8 = undefined;
                const size = try entry.dir.readLink(io, entry.basename, &buffer);
                link = try arena.dupe(u8, buffer[0..size]);
                if (std.mem.eql(u8, path, ".ssh")) {
                    if (!std.mem.eql(u8, link.?, "/mnt/ext1/.ssh")) return error.UnsafePayloadLink;
                } else {
                    // Current payload links are siblings. Reject other link forms fail-closed.
                    try validateRelative(link.?);
                    if (std.mem.indexOfScalar(u8, link.?, '/') != null) {
                        return error.UnsafePayloadLink;
                    }
                }
            },
            else => return error.UnsupportedPayloadEntry,
        }
        try entries.append(arena, .{ .path = path, .kind = entry.kind, .link = link });
    }
    return error.PayloadTooLarge;
}

fn configPreserved(path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, "etc/")) return false;
    const name = path[4..];
    if (std.mem.indexOfScalar(u8, name, '/') != null) return false;
    return std.mem.eql(u8, name, "firewall") or std.mem.endsWith(u8, name, "passwd") or
        std.mem.endsWith(u8, name, ".conf");
}

fn installServices(io: Io, arena: Allocator, trees: Trees) !void {
    const entries = try scan(io, arena, trees.payload);
    if (try kindAt(io, trees.payload, "etc/init.d") != .directory) return error.PayloadIncomplete;
    if (try kindAt(io, trees.payload, "etc/rcS") != .file) return error.PayloadIncomplete;
    const old_manifest = try read(io, arena, trees.root, manifest_path);
    if (old_manifest) |manifest| try validateManifest(manifest);
    // Preflight paths and UI before writes. Do not follow even a dangling destination link.
    for (entries) |entry| {
        const target = try arena.print("mnt/secure/{s}", .{entry.path});
        const current = try kindAt(io, trees.root, target);
        if (current) |value| {
            if (value != entry.kind) return error.TargetTypeConflict;
            if (value == .file and !configPreserved(entry.path)) {
                if (!manifestContains(old_manifest orelse "", entry.path)) {
                    return error.UnmanagedTargetExists;
                }
            }
            if (value == .sym_link) {
                var buffer: [path_size_max]u8 = undefined;
                const location = try parent(io, trees.root, target, false);
                defer location.close(io);
                const size = try location.dir.readLink(io, location.name, &buffer);
                if (!std.mem.eql(u8, buffer[0..size], entry.link.?)) {
                    return error.TargetLinkConflict;
                }
            }
        }
    }
    const settings = try read(io, arena, trees.root, settings_path) orelse
        try read(io, arena, trees.root, "ebrmain/config/settings/settings.json") orelse
        return error.BaseSettingsRequired;
    const generated_settings = try addSettings(arena, settings);
    const generated_rootsettings = try generateUI(io, arena, trees.payload, entries);
    // Save UI originals before creating the cleanup journal, including failed installs.
    try backupUI(io, arena, trees.root, settings_path, settings_backup);
    try backupUI(io, arena, trees.root, rootsettings_path, rootsettings_backup);
    var manifest: std.Io.Writer.Allocating = .init(arena);
    if (old_manifest) |old| try manifest.writer.writeAll(old);
    // Save an uninstall list before copying, so a failed copy can be cleaned up.
    for (entries) |entry| {
        if (entry.kind == .directory) continue;
        if (configPreserved(entry.path)) continue;
        const target = try arena.print("mnt/secure/{s}", .{entry.path});
        if (entry.kind == .sym_link and try kindAt(io, trees.root, target) != null) {
            if (!manifestContains(old_manifest orelse "", entry.path)) continue;
        }
        if (!manifestContains(manifest.written(), entry.path)) {
            try manifest.writer.print("{s}\n", .{entry.path});
        }
    }
    try validateManifest(manifest.written());
    try write(io, trees.root, .{ .path = manifest_path, .data = manifest.written() });
    for (entries) |entry| {
        const target = try arena.print("mnt/secure/{s}", .{entry.path});
        switch (entry.kind) {
            .directory => {
                const directory = try openPath(io, trees.root, target, true);
                directory.close(io);
            },
            .file => {
                if (configPreserved(entry.path)) {
                    if (try read(io, arena, trees.root, target)) |existing| {
                        const backup = try arena.print("{s}{s}", .{ config_backup, entry.path });
                        try write(io, trees.root, .{ .path = backup, .data = existing });
                        continue;
                    }
                }
                try copy(io, trees, .{ .source = entry.path, .target = target });
            },
            .sym_link => {
                if (try kindAt(io, trees.root, target) == null) {
                    const location = try parent(io, trees.root, target, true);
                    defer location.close(io);
                    try location.dir.symLink(io, entry.link.?, location.name, .{});
                }
            },
            else => unreachable,
        }
    }
    const directories = [_][]const u8{
        "mnt/ext1/public_html", "mnt/ext1/public", "mnt/ext1/.ssh", "mnt/ext1/system/etc/init.d",
    };
    for (directories) |path| {
        const directory = try openPath(io, trees.root, path, true);
        directory.close(io);
    }
    try writeIfMissing(io, trees.root, .{
        .path = "mnt/ext1/public_html/index.html",
        .data = "*.html files are served from here if 'HTTP server' option is enabled. " ++
            "dynamic pages can be served by *.cgi scripts.\n",
    });
    try writeIfMissing(io, trees.root, .{
        .path = "mnt/ext1/public/README.txt",
        .data = "Files in here are served to public via smb:\\\\pocketbook\\public, " ++
            "ftp://anonymous@pocketbook and http://pocketbook/public/\n",
    });
    if (try kindAt(io, trees.root, "mnt/secure/etc/passwd") == null) {
        if (try kindAt(io, trees.root, "mnt/ext1/rootpassword.txt") == null) {
            var random: [16]u8 = undefined;
            io.random(&random);
            const password = std.fmt.bytesToHex(random, .lower);
            const setting = try arena.print("password={s}\n", .{password});
            try write(io, trees.root, .{ .path = "mnt/ext1/rootpassword.txt", .data = setting });
        }
    }
    try write(io, trees.root, .{ .path = settings_path, .data = generated_settings });
    try write(io, trees.root, .{ .path = rootsettings_path, .data = generated_rootsettings });
    // Commit the version last. Failed installs are not reported as complete.
    try write(io, trees.root, .{ .path = "mnt/secure/.pkgver", .data = "zig-0.1.0\n" });
}

fn writeIfMissing(io: Io, root: Dir, options: struct {
    path: []const u8,
    data: []const u8,
}) !void {
    if (try kindAt(io, root, options.path) == null) {
        try write(io, root, .{ .path = options.path, .data = options.data });
    }
}

fn addSettings(arena: Allocator, original: []const u8) ![]const u8 {
    const parsed = std.json.parseFromSlice(std.json.Value, arena, original, .{}) catch
        return error.InvalidBaseSettings;
    defer parsed.deinit();
    if (parsed.value != .array) return error.InvalidBaseSettings;
    const text = std.mem.trim(u8, original, " \r\n\t");
    if (text.len < 2 or text[0] != '[' or text[text.len - 1] != ']') {
        return error.InvalidBaseSettings;
    }
    for (parsed.value.array.items) |item| {
        if (item != .object) continue;
        if (item.object.get("from_file")) |value| {
            if (value == .string) {
                if (std.mem.eql(u8, value.string, "./rootsettings.json")) return original;
            }
        }
    }
    const rest = std.mem.trimStart(u8, text[1..], " \r\n\t");
    const separator: []const u8 = if (rest[0] == ']') "" else ",";
    return arena.print(
        "[\n{{\"control_type\":\"submenu\",\"icon_id\":\"ci_system\"," ++
            "\"from_file\":\"./rootsettings.json\",\"title_id\":\"Rooted device settings\"}}" ++
            "{s}\n{s}\n",
        .{ separator, rest },
    );
}

fn generateUI(io: Io, arena: Allocator, payload: Dir, entries: []const Entry) ![]const u8 {
    var output: Io.Writer.Allocating = .init(arena);
    try output.writer.writeAll(
        "[\n{\"control_type\":\"executable\",\"icon_id\":\"ci_softwareinfo\"," ++
            "\"id\":\"rootstatus\",\"storage\":[\"/mnt/secure/bin/sysstat.app\"]," ++
            "\"title_id\":\"System status\"},\n" ++
            "{\"control_type\":\"executable\",\"icon_id\":\"ci_swupdate\"," ++
            "\"id\":\"rootapply\",\"storage\":[\"/mnt/secure/bin/applysettings.app\"]," ++
            "\"title_id\":\"Reboot to apply changes\"},\n" ++
            "{\"id\":\"password_set\",\"title_id\":\"Root password\"," ++
            "\"icon_id\":\"ci_set_password\",\"control_type\":\"edit\",\"kind\":\"text\"," ++
            "\"default\":\"(keep unchanged)\"," ++
            "\"storage\":[\"/mnt/ext1/rootpassword.txt, password\"]}",
    );
    const sorted = try arena.dupe(Entry, entries);
    std.mem.sort(Entry, sorted, {}, struct {
        fn less(_: void, left: Entry, right: Entry) bool {
            return std.mem.lessThan(u8, left.path, right.path);
        }
    }.less);
    for (sorted) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.startsWith(u8, entry.path, "etc/init.d/")) continue;
        const name = entry.path[11..];
        if (std.mem.indexOfScalar(u8, name, '/') != null) continue;
        if (!std.mem.endsWith(u8, name, ".sh") or name.len <= 6) continue;
        const content = (try read(io, arena, payload, entry.path)).?;
        var lines = std.mem.splitScalar(u8, content, '\n');
        _ = lines.next();
        const description = lines.next() orelse continue;
        if (!std.mem.startsWith(u8, description, "##")) continue;
        const id = name[3 .. name.len - 3];
        for (id) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '_') return error.InvalidServiceID;
        }
        const title = try std.json.Stringify.valueAlloc(arena, description[2..], .{});
        try output.writer.print(
            ",\n{{\"id\":\"root_{s}\",\"storage\":[" ++
                "\"${{SYSTEM_CONFIG_PATH}}/rootsettings.cfg, {s}\"]," ++
                "\"values\":[\":0:@Off\",\":1:@On\"],\"control_type\":\"switch\"," ++
                "\"kind\":\"none\",\"default\":\":1:@On\",\"title_id\":{s}}}",
            .{ id, id, title },
        );
    }
    try output.writer.writeAll("\n]\n");
    return output.toOwnedSlice();
}

fn validateManifest(manifest: []const u8) !void {
    var lines = std.mem.splitScalar(u8, manifest, '\n');
    var count: u32 = 0;
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        count += 1;
        if (count > entries_max * 8) return error.ManifestTooLarge;
        try validateServicePath(line);
    }
}

fn uninstallServices(io: Io, arena: Allocator, root: Dir) !void {
    const manifest = try read(io, arena, root, manifest_path) orelse
        return error.ManagedInstallRequired;
    try validateManifest(manifest);
    var lines = std.mem.splitScalar(u8, manifest, '\n');
    // Check every path before deleting any file.
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const target = try arena.print("mnt/secure/{s}", .{line});
        const kind = try kindAt(io, root, target);
        if (kind == .directory) return error.TargetTypeConflict;
    }
    const previous = try read(io, arena, root, settings_backup);
    lines.reset();
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        try remove(io, root, try arena.print("mnt/secure/{s}", .{line}));
    }
    if (previous) |settings| {
        try write(io, root, .{ .path = settings_path, .data = settings });
        try remove(io, root, settings_backup);
    } else {
        try remove(io, root, settings_path);
    }
    if (try read(io, arena, root, rootsettings_backup)) |previous_ui| {
        try write(io, root, .{ .path = rootsettings_path, .data = previous_ui });
        try remove(io, root, rootsettings_backup);
    } else {
        try remove(io, root, rootsettings_path);
    }
    try remove(io, root, "mnt/secure/.pkgver");
    try remove(io, root, manifest_path);
}

// Test argument safety independently of filesystem state.
test "explicit modes root and confirmation" {
    const testing = std.testing;
    try testing.expectError(error.LiveRootRefused, parse(&.{ "install", "--root", "/" }));
    try testing.expectError(error.InvalidPath, validateRoot("/tmp/../mnt"));
    try testing.expectError(error.ProtectedRootRefused, validateRoot("/mnt/image"));
    try testing.expectError(
        error.ConfirmationRequired,
        parse(&.{ "uninstall", "--root", "/tmp/a" }),
    );
    try testing.expectError(error.InvalidArguments, parse(&.{ "install", "--unknown" }));
    const options = try parse(&.{ "plan", "--root", "/tmp/image" });
    try testing.expectEqual(Mode.plan, options.mode);
}

// JSON string escaping prevents a service description from adding controls.
test "settings insertion and empty array" {
    const arena = std.testing.allocator;
    const settings = try addSettings(arena, "[\n{\"id\":\"original\"}\n]\n");
    defer arena.free(settings);
    const parsed = try std.json.parseFromSlice(std.json.Value, arena, settings, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.array.items.len);
    const empty = try addSettings(arena, "[]");
    defer arena.free(empty);
    const parsed_empty = try std.json.parseFromSlice(std.json.Value, arena, empty, .{});
    defer parsed_empty.deinit();
    try std.testing.expectEqual(@as(usize, 1), parsed_empty.value.array.items.len);
}

// Exercise actual file operations in disposable directories, never a device root.
test "service install update uninstall preserves settings configs and symlinks" {
    const io = std.testing.io;
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var root = try openPath(io, temporary.dir, "root", true);
    defer root.close(io);
    var payload = try openPath(io, temporary.dir, "payload", true);
    defer payload.close(io);
    const original = "[{\"id\":\"original\"}]\n";
    try write(io, root, .{ .path = settings_path, .data = original });
    const original_ui = "[{\"id\":\"user-ui\"}]\n";
    try write(io, root, .{ .path = rootsettings_path, .data = original_ui });
    try write(io, root, .{ .path = "mnt/secure/su", .data = "existing privileged helper" });
    try write(io, root, .{ .path = "mnt/secure/etc/local.conf", .data = "user config" });
    try write(io, payload, .{ .path = "etc/rcS", .data = "#!/bin/sh\n" });
    try write(io, payload, .{ .path = "etc/local.conf", .data = "default config" });
    try write(io, payload, .{
        .path = "etc/init.d/10-test.sh",
        .data = "#!/bin/sh\n##Service with \"quotes\"\n",
    });
    try write(io, payload, .{ .path = "bin/service", .data = "version one" });
    var binaries = try openPath(io, payload, "bin", false);
    defer binaries.close(io);
    try binaries.symLink(io, "service", "alias", .{});
    try payload.symLink(io, "/mnt/ext1/.ssh", ".ssh", .{});
    const trees: Trees = .{ .root = root, .payload = payload };
    try write(io, root, .{ .path = "mnt/secure/bin/service", .data = "unmanaged" });
    try std.testing.expectError(error.UnmanagedTargetExists, installServices(io, arena, trees));
    try std.testing.expectEqualStrings(
        "unmanaged",
        (try read(io, arena, root, "mnt/secure/bin/service")).?,
    );
    try remove(io, root, "mnt/secure/bin/service");
    try installServices(io, arena, trees);
    try std.testing.expectEqualStrings(original, (try read(io, arena, root, settings_backup)).?);
    try std.testing.expectEqualStrings(
        "user config",
        (try read(io, arena, root, "mnt/secure/etc/local.conf")).?,
    );
    const ui = (try read(io, arena, root, rootsettings_path)).?;
    const parsed_ui = try std.json.parseFromSlice(std.json.Value, arena, ui, .{});
    try std.testing.expectEqual(@as(usize, 4), parsed_ui.value.array.items.len);
    try std.testing.expectEqualStrings(
        "Service with \"quotes\"",
        parsed_ui.value.array.items[3].object.get("title_id").?.string,
    );
    const installed = (try read(io, arena, root, settings_path)).?;
    const parsed_settings = try std.json.parseFromSlice(std.json.Value, arena, installed, .{});
    try std.testing.expectEqual(@as(usize, 2), parsed_settings.value.array.items.len);
    var link_buffer: [path_size_max]u8 = undefined;
    const link_size = try root.readLink(io, "mnt/secure/.ssh", &link_buffer);
    try std.testing.expectEqualStrings("/mnt/ext1/.ssh", link_buffer[0..link_size]);
    try write(io, payload, .{ .path = "bin/service", .data = "version two" });
    const first_manifest = (try read(io, arena, root, manifest_path)).?;
    for (0..10) |_| try installServices(io, arena, trees);
    try std.testing.expectEqualStrings(
        first_manifest,
        (try read(io, arena, root, manifest_path)).?,
    );
    try std.testing.expectEqualStrings(
        "version two",
        (try read(io, arena, root, "mnt/secure/bin/service")).?,
    );
    try write(io, root, .{ .path = "mnt/secure/bin/user-file", .data = "keep" });
    try uninstallServices(io, arena, root);
    try std.testing.expectEqualStrings(original, (try read(io, arena, root, settings_path)).?);
    try std.testing.expectEqualStrings(
        original_ui,
        (try read(io, arena, root, rootsettings_path)).?,
    );
    try std.testing.expectEqualStrings(
        "user config",
        (try read(io, arena, root, "mnt/secure/etc/local.conf")).?,
    );
    try std.testing.expectEqual(@as(?Io.File.Kind, null), try kindAt(io, root, manifest_path));
    try std.testing.expectEqual(
        @as(?Io.File.Kind, null),
        try kindAt(io, root, "mnt/secure/bin/service"),
    );
    try std.testing.expectEqualStrings(
        "keep",
        (try read(io, arena, root, "mnt/secure/bin/user-file")).?,
    );
    try std.testing.expectEqualStrings(
        "existing privileged helper",
        (try read(io, arena, root, "mnt/secure/su")).?,
    );
    try std.testing.expectEqualStrings(
        "user config",
        (try read(io, arena, root, config_backup ++ "etc/local.conf")).?,
    );
}

// A link inside the target must not redirect writes to another tree.
test "destination links and reserved payload paths fail before writes" {
    const io = std.testing.io;
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var root = try openPath(io, temporary.dir, "root", true);
    defer root.close(io);
    var payload = try openPath(io, temporary.dir, "payload", true);
    defer payload.close(io);
    var outside = try openPath(io, temporary.dir, "outside", true);
    defer outside.close(io);
    try write(io, outside, .{ .path = "sentinel", .data = "untouched" });
    try root.symLink(io, "../outside", "mnt", .{});
    try write(io, payload, .{ .path = "etc/rcS", .data = "rcS" });
    try write(io, payload, .{ .path = "etc/init.d/10-test.sh", .data = "#!/bin/sh\n##Test\n" });
    if (installServices(io, arena, .{ .root = root, .payload = payload })) {
        return error.TestExpectedError;
    } else |_| {}
    try std.testing.expectEqualStrings(
        "untouched",
        (try read(io, arena, outside, "sentinel")).?,
    );
    try std.testing.expectError(error.ReservedPayloadPath, validateServicePath("su"));
    try std.testing.expectError(error.ReservedPayloadPath, validateManifest("su\n"));
    try std.testing.expectError(error.InvalidPath, validateManifest("etc/../../outside\n"));
    try payload.symLink(io, "../../outside", "bin", .{});
    try std.testing.expectError(error.InvalidPath, scan(io, arena, payload));
}

// Staging copies data and strips privilege bits. It never calls the copied programs.
test "jailbreak payload staging and removal" {
    const io = std.testing.io;
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var root = try openPath(io, temporary.dir, "root", true);
    defer root.close(io);
    var payload = try openPath(io, temporary.dir, "payload", true);
    defer payload.close(io);
    try write(io, payload, .{ .path = "su", .data = "dummy helper" });
    try std.testing.expectError(
        error.PayloadIncomplete,
        installJailbreak(io, arena, .{ .root = root, .payload = payload }),
    );
    try std.testing.expectEqual(
        @as(?Io.File.Kind, null),
        try kindAt(io, root, "var/tmp/pbjb-jailbreak/su"),
    );
    try write(io, payload, .{ .path = "jailbreak", .data = "dummy payload" });
    try installJailbreak(io, arena, .{ .root = root, .payload = payload });
    const stat = try root.statFile(io, "var/tmp/pbjb-jailbreak/su", .{});
    try std.testing.expectEqual(@as(u32, 0o755), stat.permissions.toMode() & 0o7777);
    const absolute = try root.realPathFileAlloc(io, ".", arena);
    try run(io, arena, .jailbreak, .{ .mode = .uninstall, .root = absolute, .confirm = true });
    try std.testing.expectEqual(
        @as(?Io.File.Kind, null),
        try kindAt(io, root, "var/tmp/pbjb-jailbreak/su"),
    );
}

fn manifestContains(manifest: []const u8, path: []const u8) bool {
    var lines = std.mem.splitScalar(u8, manifest, '\n');
    while (lines.next()) |line| {
        if (std.mem.eql(u8, line, path)) return true;
    }
    return false;
}

fn backupUI(
    io: Io,
    arena: Allocator,
    root: Dir,
    source: []const u8,
    backup: []const u8,
) !void {
    if (try read(io, arena, root, backup) == null) {
        if (try read(io, arena, root, source)) |original| {
            try write(io, root, .{ .path = backup, .data = original });
        }
    }
}
