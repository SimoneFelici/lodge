const std = @import("std");
const Vm = @import("Vm.zig");

const Settings = @This();
const file_name = "settings.zon";

order: []const []const u8 = &.{},

pub fn load(arena: std.mem.Allocator, io: std.Io, config_dir: std.Io.Dir) !Settings {
    const source = config_dir.readFileAllocOptions(io, file_name, arena, .unlimited, .of(u8), 0) catch |err| switch (err) {
        error.FileNotFound => return .{},
        else => |e| return e,
    };

    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(Settings, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    });
}

pub fn save(self: Settings, io: std.Io, config_dir: std.Io.Dir) !void {
    var atomic_file = try config_dir.createFileAtomic(io, file_name, .{ .replace = true });
    defer atomic_file.deinit(io);

    var buffer: [1024]u8 = undefined;
    var file_writer = atomic_file.file.writer(io, &buffer);
    try std.zon.stringify.serialize(self, .{}, &file_writer.interface);
    try file_writer.interface.flush();

    try atomic_file.replace(io);
}

pub fn sort(self: Settings, vms: []Vm) void {
    std.mem.sort(Vm, vms, self.order, lessThan);
}

fn lessThan(order: []const []const u8, a: Vm, b: Vm) bool {
    return position(order, a) < position(order, b);
}

fn position(order: []const []const u8, vm: Vm) usize {
    for (order, 0..) |folder, i| {
        if (std.mem.eql(u8, folder, vm.folder)) return i;
    }
    return order.len;
}
