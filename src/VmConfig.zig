const std = @import("std");

const VmConfig = @This();
pub const file_name = "config.zon";

version: u32 = 1,
name: []const u8,
os: Os,
cores: u32 = 4,
ram_mib: u32 = 4096,
iso: ?[]const u8 = null,
gpu_acceleration: bool = true,
network: Network = .nat,
firmware: Firmware = .bios,

pub const Firmware = enum { uefi, bios };

pub const Network = enum { nat, off };
pub const Os = enum {
    linux,
    bsd,
    windows,

    /// ISO 9660
    pub fn fromIso(io: std.Io, path: []const u8) !Os {
        const file = try std.Io.Dir.openFileAbsolute(io, path, .{});
        defer file.close(io);

        var descriptor: [2048]u8 = undefined;
        const len = try file.readPositionalAll(io, &descriptor, 16 * descriptor.len);
        if (len < descriptor.len or !std.mem.eql(u8, descriptor[0..6], "\x01CD001")) return error.NotAnIso;

        const system = descriptor[8..40];
        const publisher = descriptor[318..446];
        if (std.mem.find(u8, system, "BSD") != null) return .bsd;
        if (std.mem.find(u8, publisher, "MICROSOFT") != null) return .windows;
        return .linux;
    }
};

pub fn parse(arena: std.mem.Allocator, source: [:0]const u8) !VmConfig {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(VmConfig, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    });
}

/// Read config from the VM folder
pub fn load(arena: std.mem.Allocator, io: std.Io, vm_dir: std.Io.Dir) !VmConfig {
    const source = try vm_dir.readFileAllocOptions(io, file_name, arena, .unlimited, .of(u8), 0);
    return parse(arena, source);
}

/// Write config to the VM folder
pub fn save(config: VmConfig, io: std.Io, vm_dir: std.Io.Dir) !void {
    var atomic_file = try vm_dir.createFileAtomic(io, file_name, .{ .replace = true });
    defer atomic_file.deinit(io);

    var buffer: [1024]u8 = undefined;
    var file_writer = atomic_file.file.writer(io, &buffer);
    try std.zon.stringify.serialize(config, .{}, &file_writer.interface);
    try file_writer.interface.flush();

    try atomic_file.replace(io);
}

test "missing fields" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();

    const config = try parse(arena_state.allocator(),
        \\.{ .name = "Windows 11 x64", .os = .windows }
    );

    try std.testing.expectEqual(4, config.cores);
    try std.testing.expectEqual(Network.nat, config.network);
}

test "save and load" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const config: VmConfig = .{
        .name = "Ubuntu x64",
        .os = .linux,
        .iso = "/images/ubuntu.iso",
    };

    try config.save(std.testing.io, tmp.dir);
    const loaded = try load(arena_state.allocator(), std.testing.io, tmp.dir);

    try std.testing.expectEqualDeep(config, loaded);
}
