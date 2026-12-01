const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const tests = b.step("test", "Run host-only unit and installer fixture tests");
    const arm = b.step("arm", "Build static ARMv7 helpers and installers (never run them)");
    const arm_target = b.resolveTargetQuery(.{
        .cpu_arch = .arm,
        .cpu_model = .{ .explicit = &std.Target.arm.cpu.cortex_a7 },
        .os_tag = .linux,
        .os_version_min = .{ .semver = .{ .major = 3, .minor = 10, .patch = 65 } },
        .abi = .musleabihf,
    });

    const programs = .{
        .{ "su", "src/su.zig", true },
        .{ "jailbreak", "src/jailbreak.zig", true },
        .{ "ntlmhash", "src/ntlmhash.zig", false },
        .{ "jailbreak-installer", "scripts/jailbreak_installer.zig", false },
        .{ "services-installer", "scripts/services_installer.zig", false },
    };
    inline for (programs) |program| {
        const executable = addProgram(b, program[0], program[1], target, optimize, program[2]);
        b.installArtifact(executable);

        const arm_executable = addProgram(
            b,
            program[0],
            program[1],
            arm_target,
            .safe,
            program[2],
        );
        const install_arm = b.addInstallArtifact(arm_executable, .{
            .dest_dir = .{ .override = .{ .custom = "armv7/bin" } },
        });
        arm.dependOn(&install_arm.step);

        // Tests always use the build host, including when -Dtarget selects ARM.
        const unit = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(program[1]),
                .target = b.graph.host,
                .optimize = .debug,
                .link_libc = program[2],
            }),
        });
        tests.dependOn(&b.addRunArtifact(unit).step);
    }

    // Keep the historical module selection as data, not a first-party C header.
    var header: std.Io.Writer.Allocating = .init(b.allocator);
    header.writer.writeAll("// Generated from assets/lighttpd-modules.txt.\n") catch @panic("OOM");
    var modules = std.mem.tokenizeAny(u8, @embedFile("assets/lighttpd-modules.txt"), "\r\n");
    while (modules.next()) |module| {
        std.debug.assert(std.mem.startsWith(u8, module, "mod_"));
        for (module) |byte| std.debug.assert(std.ascii.isAlphanumeric(byte) or byte == '_');
        header.writer.print("PLUGIN_INIT({s})\n", .{module}) catch @panic("OOM");
    }
    const generated_header = b.addWriteFiles().add("plugin-static.h", header.written());
    const install_header = b.addInstallFile(generated_header, "legacy/plugin-static.h");
    b.step("lighttpd-header", "Generate the historical Lighttpd module header")
        .dependOn(&install_header.step);

    const format = b.addFmt(.{
        .paths = b.pathList(&.{ "build.zig", "src", "scripts" }),
        .check = true,
    });
    b.step("fmt", "Check Zig source formatting").dependOn(&format.step);
}

fn addProgram(
    b: *std.Build,
    name: []const u8,
    source: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    link_libc: bool,
) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = name,
        // GNU libc uses dynamic linking on Nix. The ARM musl build is always static.
        .linkage = if (link_libc and !target.result.abi.isMusl()) .dynamic else .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path(source),
            .target = target,
            .optimize = optimize,
            .link_libc = link_libc,
        }),
    });
}
