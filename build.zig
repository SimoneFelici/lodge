const std = @import("std");

const glyphs: []const []const u8 = &.{
    "md-plus",   "md-play",         "md-power",       "md-power_plug_off",
    "md-pencil", "md-content_save", "md-folder_open", "md-close",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dvui = b.dependency("dvui", .{ .target = target, .optimize = optimize, .backend = .sdl3 }).module("dvui_sdl3");
    const known_folders = b.dependency("known_folders", .{ .target = target, .optimize = optimize }).module("known-folders");
    const qmp = b.dependency("qmp", .{ .target = target, .optimize = optimize }).module("qmp");
    const nerd_symbols = b.dependency("zig_nerd_symbols", .{ .glyphs = glyphs, .mono = true }).module("nerd_symbols");

    const exe = b.addExecutable(.{
        .name = "lodge",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "dvui", .module = dvui },
                .{ .name = "known_folders", .module = known_folders },
                .{ .name = "qmp", .module = qmp },
                .{ .name = "nerd_symbols", .module = nerd_symbols },
            },
        }),
    });

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
