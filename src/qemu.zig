const std = @import("std");

const VmConfig = @import("VmConfig.zig");

const uefi_code = "/usr/share/edk2/x64/OVMF_CODE.4m.fd";
const uefi_secure_code = "/usr/share/edk2/x64/OVMF_CODE.secboot.4m.fd";
pub const uefi_vars = "/usr/share/edk2/x64/OVMF_VARS.4m.fd";

/// QEMU cmds
pub fn args(arena: std.mem.Allocator, config: VmConfig, socket: std.Io.File.Handle, tpm: ?std.Io.File.Handle) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;

    // VM
    try list.appendSlice(arena, &.{
        "qemu-system-x86_64",
        "-nodefaults",
        "-accel",
        "kvm",
        "-machine",
        "q35,vmport=off",
        "-cpu",
        "host",
        "-smp",
        try std.fmt.allocPrint(arena, "sockets=1,cores={d},threads=1", .{config.cores}),
        "-m",
        try std.fmt.allocPrint(arena, "{d}M", .{config.ram_mib}),
    });

    // Firmware
    if (config.firmware == .uefi) {
        // Use Secure Boot on Windows
        const secure = config.os == .windows;
        if (secure) try list.appendSlice(arena, &.{ "-global", "driver=cfi.pflash01,property=secure,value=on" });
        try list.appendSlice(arena, &.{
            "-drive",
            try std.fmt.allocPrint(arena, "if=pflash,format=raw,readonly=on,file={s}", .{if (secure) uefi_secure_code else uefi_code}),
            "-drive",
            "if=pflash,format=raw,file=uefi-vars.fd",
        });
    }

    // TPM
    if (tpm) |fd| {
        try list.appendSlice(arena, &.{
            "-chardev",
            try std.fmt.allocPrint(arena, "socket,id=tpm,fd={d}", .{fd}),
            "-tpmdev",
            "emulator,id=tpm,chardev=tpm",
            "-device",
            "tpm-crb,tpmdev=tpm",
        });
    }

    // QMP
    try list.appendSlice(arena, &.{
        "-chardev",
        try std.fmt.allocPrint(arena, "socket,id=qmp,fd={d},server=on,wait=off", .{socket}),
        "-object",
        "monitor-qmp,id=monitor,chardev=qmp",
    });

    // Display
    if (config.gpu_acceleration and config.os == .linux) {
        try list.appendSlice(arena, &.{
            "-device",
            "virtio-vga-gl,hostmem=8G,blob=on,venus=on",
            "-display",
            "gtk,gl=on,window-close=off",
        });
    } else {
        try list.appendSlice(arena, &.{ "-vga", "virtio", "-display", "gtk,window-close=off" });
    }

    // Input
    try list.appendSlice(arena, &.{ "-device", "qemu-xhci", "-device", "usb-tablet" });

    // Disks
    try list.appendSlice(arena, &.{
        "-blockdev",
        "driver=qcow2,node-name=disk,discard=unmap,file.driver=file,file.filename=disk.qcow2",
        "-device",
        "virtio-blk-pci,drive=disk",
    });
    if (config.iso) |iso| {
        try list.appendSlice(arena, &.{ "-cdrom", iso });
    }

    // Audio
    try list.appendSlice(arena, &.{ "-audiodev", "pa,id=audio" });
    switch (config.os) {
        .linux => try list.appendSlice(arena, &.{ "-device", "virtio-sound-pci,audiodev=audio,streams=1" }),
        .bsd, .windows => try list.appendSlice(arena, &.{ "-device", "ich9-intel-hda", "-device", "hda-output,audiodev=audio" }),
    }

    // Network
    switch (config.network) {
        .nat => try list.appendSlice(arena, &.{ "-nic", "passt,model=virtio-net-pci" }),
        .off => try list.appendSlice(arena, &.{ "-nic", "none" }),
    }

    return list.items;
}

pub fn createDisk(arena: std.mem.Allocator, io: std.Io, vm_dir: std.Io.Dir, size_gib: u32) !void {
    const res = try std.process.run(arena, io, .{
        .argv = &.{
            "qemu-img",
            "create",
            "-f",
            "qcow2",
            "disk.qcow2",
            try std.fmt.allocPrint(arena, "{d}G", .{size_gib}),
        },
        .cwd = .{ .dir = vm_dir },
    });

    switch (res.term) {
        .exited => |code| if (code == 0) return,
        else => {},
    }
    std.log.err("qemu-img: {s}", .{res.stderr});
    return error.CreateDiskFailed;
}
