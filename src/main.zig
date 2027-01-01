const std = @import("std");
const dvui = @import("dvui");
const known_folders = @import("known_folders");
const nerd = @import("nerd_symbols").glyphs;

const Vm = @import("Vm.zig");
const NewVm = @import("NewVm.zig");
const EditVm = @import("EditVm.zig");
const Host = @import("Host.zig");
const Settings = @import("Settings.zig");
const Connection = @import("Connection.zig");

var new_vm: NewVm = .{};
var edit_vm: EditVm = .{};
var host: Host = undefined;
var runtime_path: []const u8 = undefined;
var connections: std.StringHashMapUnmanaged(*Connection) = .empty;
var closing: bool = false;

pub const dvui_app: dvui.App = .{
    .config = .{ .startFn = startOptions },
    .frameFn = appFrame,
    .initFn = appInit,
    .deinitFn = appDeinit,
};

fn startOptions() dvui.App.StartOptions {
    _ = dvui.backend.c.SDL_SetAppMetadata(
        "lodge",
        "0.1.0",
        "industries.eternalblue.lodge",
    );

    return .{
        .size = .{ .w = 800.0, .h = 600.0 },
        .title = "lodge",
        .app = "lodge",
        .org = "industries.eternalblue",
        .window_init_options = .{ .keybinds_zoom = true },
    };
}

pub const main = dvui.App.main;
pub const panic = dvui.App.panic;

pub const std_options: std.Options = .{
    .logFn = dvui.App.logFn,
};

var vms_dir: std.Io.Dir = undefined;
var config_dir: std.Io.Dir = undefined;
var settings: Settings = .{};
var vms: []Vm = &.{};

pub fn appInit(win: *dvui.Window) !void {
    const init = dvui.App.main_init.?;
    const arena = init.arena.allocator();
    try win.addFont("nerd", @import("nerd_symbols").font, null);

    // lodge folders
    vms_dir = try openDir(.data);
    config_dir = try openDir(.local_configuration);
    const runtime = try known_folders.getPath(init.io, arena, init.environ_map, .runtime) orelse return error.FolderNotFound;
    runtime_path = try std.Io.Dir.path.join(arena, &.{ runtime, "lodge" });
    try std.Io.Dir.cwd().createDirPath(init.io, runtime_path);

    settings = Settings.load(arena, init.io, config_dir) catch |err| blk: {
        std.log.warn("cannot read settings.zon: {t}", .{err});
        break :blk .{};
    };
    try loadVms();
    host = try Host.read();

    // Scan for running VMs
    for (vms) |vm| connect(vm, win) catch |err| switch (err) {
        error.FileNotFound, error.ConnectionRefused => {},
        else => std.log.warn("cannot connect to {s}: {t}", .{ vm.config.name, err }),
    };
}

pub fn appDeinit(win: *dvui.Window) void {
    _ = win;
    const init = dvui.App.main_init.?;
    var iterator = connections.valueIterator();
    while (iterator.next()) |connection| connection.*.close(init.gpa, init.io);
    connections.deinit(init.gpa);
    vms_dir.close(dvui.App.main_init.?.io);
    config_dir.close(dvui.App.main_init.?.io);
}

pub fn appFrame() !dvui.App.Result {
    var background = dvui.box(@src(), .{}, .{
        .expand = .both,
        .background = true,
        .style = .window,
    });
    defer background.deinit();

    if (dvui.button(@src(), nerd.md_plus, .{}, .{ .font = .find(.{ .family = "nerd" }), .style = .highlight })) new_vm = .{ .open = true };

    vmList();

    const created = new_vm.frame(vms_dir, host);
    const edited = edit_vm.frame(vms_dir, host);
    if (created or edited) {
        loadVms() catch |err| std.log.err("cannot read VM list: {t}", .{err});
        settings.save(dvui.io, config_dir) catch |err| std.log.err("cannot save settings.zon: {t}", .{err});
    }

    if (!vmsRunning()) return if (closing) .close else .ok;

    for (dvui.events()) |*event| {
        if ((event.evt == .window and event.evt.window.action == .close) or (event.evt == .app and event.evt.app.action == .quit)) {
            event.handle(@src(), dvui.currentWindow().data());
            dvui.dialog(@src(), .{}, .{
                .title = "Virtual machines running",
                .message = "Closing lodge will force off all running VMs.",
                .ok_label = "Force off",
                .cancel_label = "Cancel",
                .default = .cancel,
                .callafterFn = closeLodge,
            });
        }
    }

    return .ok;
}

fn vmList() void {
    var scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both });
    defer scroll.deinit();

    var reorder = dvui.reorder(@src(), .{}, .{ .expand = .horizontal });
    defer reorder.deinit();

    var rows = dvui.box(@src(), .{}, .{ .expand = .both });
    defer rows.deinit();

    var dragged: ?usize = null;
    var target: ?usize = null;

    for (vms, 0..) |vm, i| {
        var reorderable = reorder.reorderable(@src(), .{}, .{
            .id_extra = i,
            .expand = .horizontal,
        });
        defer reorderable.deinit();

        if (reorderable.removed()) {
            dragged = i;
        } else if (reorderable.insertBefore()) {
            target = i;
        }

        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
            .expand = .both,
            .background = true,
            .style = .window,
        });
        defer row.deinit();

        _ = dvui.ReorderWidget.draggable(@src(), .{ .reorderable = reorderable }, .{
            .min_size_content = .all(22),
            .gravity_y = 0.5,
        });

        dvui.label(@src(), "{s}", .{vm.config.name}, .{ .gravity_y = 0.5 });

        const connection = connections.get(vm.folder);
        const state: Connection.State = if (connection) |open| open.state.load(.acquire) else .stopped;
        switch (state) {
            .stopped => if (dvui.button(@src(), nerd.md_play, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0, .gravity_y = 0.5, .style = .highlight })) {
                startVm(vm) catch |err| dvui.dialog(@src(), .{}, .{
                    .id_extra = i,
                    .title = vm.config.name,
                    .message = switch (err) {
                        error.DiskNotFound => "disk.qcow2 is missing from the virtual machine folder",
                        else => @errorName(err),
                    },
                });
            },
            .starting => dvui.label(@src(), "Starting", .{}, .{ .gravity_x = 1.0, .gravity_y = 0.5 }),
            .running => {
                if (dvui.button(@src(), nerd.md_power, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0, .gravity_y = 0.5 })) connection.?.send("system_powerdown");
                if (dvui.button(@src(), nerd.md_power_plug_off, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0, .gravity_y = 0.5, .style = .err })) {
                    dvui.dialog(@src(), .{ .folder = vm.folder }, .{
                        .id_extra = i,
                        .title = vm.config.name,
                        .message = "Unsaved work in the virtual machine will be lost.",
                        .ok_label = "Force off",
                        .cancel_label = "Cancel",
                        .default = .cancel,
                        .callafterFn = forceOff,
                    });
                }
            },
            .failed => {
                connections.fetchRemove(vm.folder).?.value.close(dvui.App.main_init.?.gpa, dvui.io);
                dvui.dialog(@src(), .{}, .{
                    .id_extra = i,
                    .title = vm.config.name,
                    .message = vm.readLog(dvui.currentWindow().arena(), dvui.io, vms_dir) catch |err| @errorName(err),
                    .max_size = .{ .w = 600, .h = 400 },
                });
            },
        }

        if (dvui.button(@src(), nerd.md_pencil, .{}, .{ .font = .find(.{ .family = "nerd" }), .gravity_x = 1.0, .gravity_y = 0.5 })) edit_vm = .open(vm);
    }

    // New VMs are at the bottom
    if (reorder.finalSlot()) target = vms.len;

    if (dragged != null and target != null) {
        dvui.ReorderWidget.reorderSlice(Vm, vms, dragged.?, target.?);
        updateOrder() catch |err| std.log.err("cannot update the VM order: {t}", .{err});
        settings.save(dvui.io, config_dir) catch |err| std.log.err("cannot save settings.zon: {t}", .{err});
    }
}

// Open lodge folders
fn openDir(folder: known_folders.KnownFolder) !std.Io.Dir {
    const init = dvui.App.main_init.?;

    const base = try known_folders.open(init.io, init.gpa, init.environ_map, folder, .{}) orelse return error.FolderNotFound;
    defer base.close(init.io);

    return base.createDirPathOpen(init.io, "lodge", .{
        .open_options = .{ .iterate = true },
    });
}

fn loadVms() !void {
    const init = dvui.App.main_init.?;
    const arena = init.arena.allocator();

    const list = try Vm.list(arena, init.io, vms_dir);
    settings.sort(list);
    vms = list;
    try updateOrder();
}

fn updateOrder() !void {
    const arena = dvui.App.main_init.?.arena.allocator();

    const order = try arena.alloc([]const u8, vms.len);
    for (order, vms) |*folder, vm| folder.* = vm.folder;
    settings.order = order;
}

fn startVm(vm: Vm) !void {
    const window = dvui.currentWindow();

    if (connections.fetchRemove(vm.folder)) |old| old.value.close(dvui.App.main_init.?.gpa, dvui.io);

    try vm.start(window.arena(), dvui.io, vms_dir, runtime_path);
    try connect(vm, window);
}

fn connect(vm: Vm, window: *dvui.Window) !void {
    const init = dvui.App.main_init.?;

    const connection = try Connection.open(init.gpa, init.io, window, try vm.socketPath(window.arena(), runtime_path));
    errdefer connection.close(init.gpa, init.io);
    try connections.put(init.gpa, vm.folder, connection);
}

fn forceOff(id: dvui.Id, response: dvui.enums.DialogResponse) !void {
    if (response != .ok) return;

    const folder = dvui.dataGetSlice(null, id, "folder", []u8) orelse return;
    const connection = connections.get(folder) orelse return;
    if (connection.state.load(.acquire) == .running) connection.send("quit");
}

fn vmsRunning() bool {
    var iterator = connections.valueIterator();
    while (iterator.next()) |connection| if (connection.*.state.load(.acquire) == .running) return true;
    return false;
}

fn closeLodge(_: dvui.Id, response: dvui.enums.DialogResponse) !void {
    if (response != .ok) return;

    closing = true;
    var iterator = connections.valueIterator();
    while (iterator.next()) |connection| if (connection.*.state.load(.acquire) == .running) connection.*.send("quit");
}

test {
    _ = @import("VmConfig.zig");
}
