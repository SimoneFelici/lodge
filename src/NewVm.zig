const std = @import("std");
const dvui = @import("dvui");
const nerd = @import("nerd_symbols").glyphs;

const Vm = @import("Vm.zig");
const VmConfig = @import("VmConfig.zig");
const VmSettings = @import("VmSettings.zig");
const Host = @import("Host.zig");

const NewVm = @This();

open: bool = false,
os: VmConfig.Os = .linux,
settings: VmSettings = .{},
firmware: VmConfig.Firmware = .uefi,

pub fn frame(self: *NewVm, vms_dir: std.Io.Dir, host: Host) bool {
    if (!self.open) return false;

    var window = dvui.floatingWindow(@src(), .{ .modal = true }, .{
        .min_size_content = .{ .w = 420 },
    });
    defer window.deinit();

    window.dragAreaSet(dvui.windowHeader(.{
        .title = "New virtual machine",
        .open_flag = &self.open,
    }));

    var name_entry = dvui.textEntry(@src(), .{
        .text = .{ .internal = .{ .limit = 64 } },
        .placeholder = "Name",
    }, .{ .expand = .horizontal });
    const name = name_entry.textGet();
    const enter = name_entry.enter_pressed;
    name_entry.deinit();

    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
        defer row.deinit();
        var group = dvui.radioGroup(@src(), .{}, .{ .label = .{ .text = "Operating system" } });
        defer group.deinit();

        if (dvui.dataGet(null, .zero, "os", VmConfig.Os)) |os| {
            self.os = os;
            dvui.dataRemove(null, .zero, "os");
        }

        if (dvui.radio(@src(), self.os == .linux, "Linux", .{})) self.os = .linux;
        if (dvui.radio(@src(), self.os == .bsd, "BSD", .{})) self.os = .bsd;
        if (dvui.radio(@src(), self.os == .windows, "Windows", .{})) self.os = .windows;
    }

    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
        defer row.deinit();
        var group = dvui.radioGroup(@src(), .{}, .{ .label = .{ .text = "Firmware" } });
        defer group.deinit();

        if (dvui.radio(@src(), self.firmware == .uefi, "UEFI", .{})) self.firmware = .uefi;
        if (dvui.radio(@src(), self.firmware == .bios, "BIOS", .{})) self.firmware = .bios;
    }

    self.settings.coresSlider(host);
    self.settings.memorySlider(host);
    self.settings.diskSlider();
    self.settings.isoPicker();
    self.settings.gpuCheckbox(self.os);
    self.settings.networkCheckbox();

    const clicked = dvui.button(@src(), nerd.md_content_save, .{}, .{ .font = .find(.{ .family = "nerd" }), .style = .highlight, .gravity_x = 1.0 });
    if (!clicked and !enter) return false;

    self.create(name, vms_dir) catch |err| {
        dvui.toast(@src(), .{
            .subwindow_id = window.data().id,
            .message = switch (err) {
                error.PathAlreadyExists => "A virtual machine with this name already exists",
                error.InvalidName => "Invalid name",
                else => @errorName(err),
            },
        });
        return false;
    };

    self.open = false;
    return true;
}

fn create(self: *NewVm, name: []const u8, vms_dir: std.Io.Dir) !void {
    var config: VmConfig = .{
        .name = std.mem.trim(u8, name, &std.ascii.whitespace),
        .os = self.os,
        .firmware = self.firmware,
    };
    self.settings.apply(&config);
    try Vm.create(dvui.currentWindow().arena(), dvui.io, vms_dir, config, self.settings.disk_gib);
}
