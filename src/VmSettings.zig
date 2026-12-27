const std = @import("std");
const dvui = @import("dvui");
const VmConfig = @import("VmConfig.zig");
const Host = @import("Host.zig");

const VmSettings = @This();

const c = dvui.backend.c;
const iso_filter = [_]c.SDL_DialogFileFilter{.{ .name = "ISO images (*.iso)", .pattern = "iso" }};

cores: f32 = 4,
ram_gib: f32 = 4,
disk_gib: f32 = 64,
iso: ?[]const u8 = null,

pub fn coresSlider(self: *VmSettings, host: Host) void {
    _ = dvui.sliderEntry(@src(), "CPU cores: {d:0.0}", .{
        .value = &self.cores,
        .min = 1,
        .max = @floatFromInt(host.cores),
        .interval = 1,
    }, .{ .expand = .horizontal });
}

pub fn memorySlider(self: *VmSettings, host: Host) void {
    _ = dvui.sliderEntry(@src(), "Memory: {d:0.0} GiB", .{
        .value = &self.ram_gib,
        .min = 1,
        .max = @floatFromInt(host.ram_gib),
        .interval = 1,
    }, .{ .expand = .horizontal });
}

pub fn diskSlider(self: *VmSettings) void {
    _ = dvui.sliderEntry(@src(), "Disk: {d:0.0} GiB", .{
        .value = &self.disk_gib,
        .min = 1,
        .max = 2048,
        .interval = 1,
    }, .{ .expand = .horizontal });
}

// The native dvui dialog is not async,
// This causes problems:
// https://github.com/btzy/nativefiledialog-extended/issues/144
pub fn isoPicker(self: *VmSettings) void {
    if (dvui.dataGetSlice(null, .zero, "iso", []const u8)) |path| self.iso = path;

    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();

    if (dvui.button(@src(), "Browse", .{}, .{ .gravity_x = 1.0 })) {
        const win = dvui.currentWindow();
        c.SDL_ShowOpenFileDialog(isoSelected, win, win.backend.impl.window, &iso_filter, 1, null, false);
    }
    dvui.label(@src(), "{s}", .{if (self.iso) |path| std.fs.path.basename(path) else "No ISO selected"}, .{ .gravity_y = 0.5 });
}

pub fn apply(self: VmSettings, config: *VmConfig) void {
    const ram_gib: u32 = @round(self.ram_gib);
    config.cores = @round(self.cores);
    config.ram_mib = ram_gib * 1024;
    config.iso = self.iso;
}

fn isoSelected(userdata: ?*anyopaque, files: [*c]const [*c]const u8, _: c_int) callconv(.c) void {
    const win: *dvui.Window = @ptrCast(@alignCast(userdata.?));
    if (files == null) {
        dvui.dialog(@src(), .{}, .{ .window = win, .title = "Cannot open file dialog", .message = std.mem.span(c.SDL_GetError()) });
        return;
    }
    if (files[0] == null) return;
    const path: []const u8 = std.mem.span(files[0]);
    dvui.dataSetSlice(win, .zero, "iso", path);
    dvui.refresh(win, @src(), null);
}
