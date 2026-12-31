const std = @import("std");
const dvui = @import("dvui");
const nerd = @import("nerd_symbols").glyphs;

const Vm = @import("Vm.zig");
const VmSettings = @import("VmSettings.zig");
const Host = @import("Host.zig");

const EditVm = @This();

vm: ?Vm = null,
settings: VmSettings = .{},

pub fn open(vm: Vm) EditVm {
    return .{ .vm = vm, .settings = .fromConfig(vm.config) };
}

pub fn frame(self: *EditVm, vms_dir: std.Io.Dir, host: Host) bool {
    const vm = self.vm orelse return false;

    var window = dvui.floatingWindow(@src(), .{ .modal = true }, .{
        .min_size_content = .{ .w = 420 },
    });
    defer window.deinit();

    var keep_open = true;
    window.dragAreaSet(dvui.windowHeader(.{
        .title = vm.config.name,
        .open_flag = &keep_open,
    }));
    if (!keep_open) self.vm = null;

    self.settings.coresSlider(host);
    self.settings.memorySlider(host);
    self.settings.isoPicker();
    self.settings.gpuCheckbox(vm.config.os);
    self.settings.networkCheckbox();

    if (!dvui.button(@src(), nerd.md_content_save, .{}, .{ .font = .find(.{ .family = "nerd" }), .style = .highlight, .gravity_x = 1.0 })) return false;

    self.save(vm, vms_dir) catch |err| {
        dvui.toast(@src(), .{
            .subwindow_id = window.data().id,
            .message = @errorName(err),
        });
        return false;
    };

    self.vm = null;
    return true;
}

fn save(self: EditVm, vm: Vm, vms_dir: std.Io.Dir) !void {
    const vm_dir = try vms_dir.openDir(dvui.io, vm.folder, .{});
    defer vm_dir.close(dvui.io);

    var config = vm.config;
    self.settings.apply(&config);
    try config.save(dvui.io, vm_dir);
}
