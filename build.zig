const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const ascii_dir = b.option(
        []const u8,
        "ascii-dir",
        "Directory containing custom ASCII logos",
    ) orelse "/usr/local/share/shitfetch/ascii";

    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", "2.0.0");
    build_options.addOption([]const u8, "ascii_dir", ascii_dir);

    const root_module = createModule(b, target, optimize, build_options);
    const exe = b.addExecutable(.{
        .name = "shitfetch",
        .root_module = root_module,
    });
    if (target.result.os.tag == .macos) {
        exe.rdynamic = true;
        exe.forceUndefinedSymbol("_shitfetch_mr_dump");
    }
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    b.step("run", "Run shitfetch").dependOn(&run_cmd.step);

    const test_module = createModule(b, target, optimize, build_options);
    const tests = b.addTest(.{
        .name = "shitfetch-test",
        .root_module = test_module,
    });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run unit tests").dependOn(&run_tests.step);

    const install_tests = b.addInstallArtifact(tests, .{});
    b.step("test-bin", "Build unit test binary without running").dependOn(&install_tests.step);

    const check_module = createModule(b, target, optimize, build_options);
    const check_exe = b.addExecutable(.{
        .name = "shitfetch",
        .root_module = check_module,
    });
    b.step("check", "Check if shitfetch compiles").dependOn(&check_exe.step);

    const obj_module = createModule(b, target, optimize, build_options);
    obj_module.stack_check = false;
    const obj = b.addObject(.{
        .name = "shitfetch",
        .root_module = obj_module,
    });
    const install_obj = b.addInstallFileWithDir(obj.getEmittedBin(), .lib, "shitfetch.o");
    b.step("obj", "Build object file without linking").dependOn(&install_obj.step);
}

fn createModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    build_options: *std.Build.Step.Options,
) *std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path("main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    mod.addOptions("build_options", build_options);
    if (target.result.os.tag == .windows) {
        mod.linkSystemLibrary("user32", .{});
        mod.linkSystemLibrary("iphlpapi", .{});
        mod.linkSystemLibrary("advapi32", .{});
        mod.linkSystemLibrary("ws2_32", .{});
    }
    return mod;
}
