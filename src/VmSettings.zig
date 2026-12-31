const std = @import("std");
const dvui = @import("dvui");
const nerd = @import("nerd_symbols").glyphs;

const VmConfig = @import("VmConfig.zig");
const Host = @import("Host.zig");

const VmSettings = @This();

const c = dvui.backend.c;
const iso_filter = [_]c.SDL_DialogFileFilter{.{ .name = "ISO images (*.iso)", .pattern = "iso" }};

cores: u32 = 4,
ram_gib: u32 = 4,
disk_gib: u32 = 64,
iso: ?[]const u8 = null,
gpu_acceleration: bool = true,
network: VmConfig.Network = .nat,

pub fn fromConfig(config: VmConfig) VmSettings {
    return .{
        .cores = config.cores,
        .ram_gib = config.ram_mib / 1024,
        .iso = config.iso,
        .gpu_acceleration = config.gpu_acceleration,
        .network = config.network,
    };
}

pub fn coresSlider(self: *VmSettings, host: Host) void {
    var cores: f32 = @floatFromInt(self.cores);
    _ = dvui.sliderEntry(@src(), "CPU cores: {d:0.0}", .{
        .value = &cores,
        .min = 1,
        .max = @floatFromInt(host.cores),
        .interval = 1,
    }, .{ .expand = .horizontal });
    self.cores = @round(cores);
}

pub fn memorySlider(self: *VmSettings, host: Host) void {
    var ram_gib: f32 = @floatFromInt(self.ram_gib);
    _ = dvui.sliderEntry(@src(), "Memory: {d:0.0} GiB", .{
        .value = &ram_gib,
        .min = 1,
        .max = @floatFromInt(host.ram_gib),
        .interval = 1,
    }, .{ .expand = .horizontal });
    self.ram_gib = @round(ram_gib);
}

pub fn diskSlider(self: *VmSettings) void {
    var disk_gib: f32 = @floatFromInt(self.disk_gib);
    _ = dvui.sliderEntry(@src(), "Disk: {d:0.0} GiB", .{
        .value = &disk_gib,
        .min = 1,
        .max = 2048,
        .interval = 1,
    }, .{ .expand = .horizontal });
    self.disk_gib = @round(disk_gib);
}

// The native dvui dialog is not async,
// This causes problems: https://github.com/david-vanderson/dvui/issues/93
// Watch: https://github.com/btzy/nativefiledialog-extended/issues/144
pub fn isoPicker(self: *VmSettings) void {
    if (dvui.dataGetSlice(null, .zero, "iso", []const u8)) |path| self.iso = path;

    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();

    if (dvui.button(@src(), nerd.md_folder_open, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0 })) {
        const win = dvui.currentWindow();
        c.SDL_ShowOpenFileDialog(isoSelected, win, win.backend.impl.window, &iso_filter, 1, null, false);
    }
    if (self.iso != null and dvui.button(@src(), nerd.md_close, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0, .style = .err })) {
        self.iso = null;
        dvui.dataRemove(null, .zero, "iso");
    }
    dvui.label(@src(), "{s}", .{if (self.iso) |path| std.fs.path.basename(path) else "No ISO selected"}, .{ .gravity_y = 0.5 });
}

pub fn gpuCheckbox(self: *VmSettings, os: VmConfig.Os) void {
    if (os != .linux) return;
    _ = dvui.checkbox(@src(), &self.gpu_acceleration, "3D acceleration", .{});
}

pub fn networkCheckbox(self: *VmSettings) void {
    var enabled = self.network != .off;
    if (dvui.checkbox(@src(), &enabled, "Network", .{})) self.network = if (enabled) .nat else .off;
}

pub fn apply(self: VmSettings, config: *VmConfig) void {
    config.cores = self.cores;
    config.ram_mib = self.ram_gib * 1024;
    config.iso = self.iso;
    config.gpu_acceleration = self.gpu_acceleration;
    config.network = self.network;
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
    if (VmConfig.Os.fromIso(dvui.io, path)) |os| {
        dvui.dataSet(win, .zero, "os", os);
    } else |err| std.log.warn("cannot detect the OS: {t}", .{err});
    dvui.refresh(win, @src(), null);
}
