const std = @import("std");
const VmConfig = @import("VmConfig.zig");
const qemu = @import("qemu.zig");

const Vm = @This();

folder: []const u8,
config: VmConfig,

pub fn create(
    arena: std.mem.Allocator,
    io: std.Io,
    vms_dir: std.Io.Dir,
    config: VmConfig,
    disk_gib: u32,
) !void {
    const name = config.name;
    if (name.len == 0 or std.mem.findScalar(u8, name, '/') != null) return error.InvalidName;

    try vms_dir.createDir(io, name, .default_dir);
    errdefer vms_dir.deleteTree(io, name) catch {};

    const vm_dir = try vms_dir.openDir(io, name, .{});
    defer vm_dir.close(io);

    try qemu.createDisk(arena, io, vm_dir, disk_gib);
    try config.save(io, vm_dir);

    if (config.firmware == .uefi) try std.Io.Dir.copyFile(.cwd(), qemu.uefi_vars, vm_dir, "uefi-vars.fd", io, .{});
}

pub fn start(vm: Vm, arena: std.mem.Allocator, io: std.Io, vms_dir: std.Io.Dir, runtime_path: []const u8) !void {
    const vm_dir = try vms_dir.openDir(io, vm.folder, .{});
    defer vm_dir.close(io);

    vm_dir.access(io, "disk.qcow2", .{}) catch return error.DiskNotFound;

    const log = try vm_dir.createFile(io, "qemu.log", .{});
    defer log.close(io);

    // VM unix socket
    const socket_path = try vm.socketPath(arena, runtime_path);
    std.Io.Dir.cwd().deleteFile(io, socket_path) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    const address: std.Io.net.UnixAddress = try .init(socket_path);
    var server = try address.listen(io, .{});
    defer server.deinit(io);
    const socket: std.Io.File = .{ .handle = server.socket.handle, .flags = .{ .nonblocking = false } };

    // Required by Windows 11
    const tpm: ?std.Io.File = if (vm.config.os == .windows and vm.config.firmware == .uefi) try startTpm(arena, io, vm_dir) else null;
    defer if (tpm) |file| file.close(io);

    const process = try std.process.spawn(io, .{
        .argv = try qemu.args(arena, vm.config, socket.handle, if (tpm) |file| file.handle else null),
        .cwd = .{ .dir = vm_dir },
        .stdin = .ignore,
        .stdout = .{ .file = log },
        .stderr = .{ .file = log },
        .inherit_files = if (tpm) |file| &.{ socket, file } else &.{socket},
    });
    (try std.Thread.spawn(.{}, waitExit, .{ process, io })).detach();
}

fn waitExit(process: std.process.Child, io: std.Io) void {
    var child = process;
    _ = child.wait(io) catch {};
}

/// Create TPM socket
fn startTpm(arena: std.mem.Allocator, io: std.Io, vm_dir: std.Io.Dir) !std.Io.File {
    const linux = std.os.linux;

    try vm_dir.createDirPath(io, "tpm");

    var pair: [2]linux.fd_t = undefined;
    switch (linux.errno(linux.socketpair(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0, &pair))) {
        .SUCCESS => {},
        else => |err| return std.posix.unexpectedErrno(err),
    }
    const qemu_socket: std.Io.File = .{ .handle = pair[0], .flags = .{ .nonblocking = false } };
    errdefer qemu_socket.close(io);
    const swtpm_socket: std.Io.File = .{ .handle = pair[1], .flags = .{ .nonblocking = false } };
    defer swtpm_socket.close(io);

    const process = try std.process.spawn(io, .{
        .argv = &.{
            "swtpm",
            "socket",
            "--tpm2",
            "--tpmstate",
            "dir=tpm",
            "--log",
            "file=swtpm.log,truncate",
            "--ctrl",
            try std.fmt.allocPrint(arena, "type=unixio,clientfd={d},terminate", .{swtpm_socket.handle}),
        },
        .cwd = .{ .dir = vm_dir },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .inherit_files = &.{swtpm_socket},
    });
    (try std.Thread.spawn(.{}, waitExit, .{ process, io })).detach();
    return qemu_socket;
}

/// Read latest QEMU VM log
pub fn readLog(vm: Vm, arena: std.mem.Allocator, io: std.Io, vms_dir: std.Io.Dir) ![]const u8 {
    const vm_dir = try vms_dir.openDir(io, vm.folder, .{});
    defer vm_dir.close(io);

    const log = try vm_dir.readFileAlloc(io, "qemu.log", arena, .unlimited);

    const last = std.mem.cutLast(u8, log, "qemu-system-x86_64: ") orelse return log;
    const message = last[1];

    if (!std.mem.startsWith(u8, message, "-")) return message;
    const option = std.mem.cut(u8, message, ": ") orelse return message;
    return option[1];
}

/// Lists folders with a config.zon
pub fn list(arena: std.mem.Allocator, io: std.Io, vms_dir: std.Io.Dir) ![]Vm {
    var vms: std.ArrayList(Vm) = .empty;

    var iterator = vms_dir.iterate();
    while (try iterator.next(io)) |item| {
        if (item.kind != .directory) continue;

        const vm_dir = vms_dir.openDir(io, item.name, .{}) catch continue;
        defer vm_dir.close(io);

        const config = VmConfig.load(arena, io, vm_dir) catch |err| {
            if (err != error.FileNotFound) {
                std.log.warn("skipping {s}: {t}", .{ item.name, err });
            }
            continue;
        };
        try vms.append(arena, .{
            .folder = try arena.dupe(u8, item.name),
            .config = config,
        });
    }

    return vms.items;
}

pub fn socketPath(vm: Vm, arena: std.mem.Allocator, runtime_path: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}/{s}.sock", .{ runtime_path, vm.folder });
}
