const std = @import("std");
const dvui = @import("dvui");
const qmp = @import("qmp");

const Connection = @This();

pub const State = enum(u8) { starting, running, stopped, failed };

stream: std.Io.net.Stream,
read_buffer: [4 * 1024]u8,
write_buffer: [1024]u8,
reader: std.Io.net.Stream.Reader,
writer: std.Io.net.Stream.Writer,
client: qmp.Client,
state: std.atomic.Value(State),
task: std.Io.Future(void),

pub fn open(gpa: std.mem.Allocator, io: std.Io, window: *dvui.Window, socket_path: []const u8) !*Connection {
    const self = try gpa.create(Connection);
    errdefer gpa.destroy(self);

    self.stream = try qmp.connect(io, .{ .unix = socket_path });
    errdefer self.stream.close(io);

    self.reader = self.stream.reader(io, &self.read_buffer);
    self.writer = self.stream.writer(io, &self.write_buffer);
    self.state = .init(.starting);
    self.task = try io.concurrent(listen, .{ self, gpa, window });
    return self;
}

pub fn close(self: *Connection, gpa: std.mem.Allocator, io: std.Io) void {
    self.task.cancel(io);
    self.stream.close(io);
    gpa.destroy(self);
}

/// read VM socket until QEMU closes
fn listen(self: *Connection, gpa: std.mem.Allocator, window: *dvui.Window) void {
    self.client = qmp.Client.init(gpa, &self.reader.interface, &self.writer.interface) catch |err| {
        std.log.err("cannot connect to QEMU: {t}", .{err});
        self.setState(.failed, window);
        return;
    };
    defer self.setState(.stopped, window);
    self.setState(.running, window);

    while (self.client.next(gpa)) |next| {
        const message = next orelse return;
        defer message.deinit();
        switch (message.value) {
            .failure => |failure| std.log.err("QEMU: {s}", .{failure.desc}),
            else => {},
        }
    } else |err| std.log.info("QMP connection closed: {t}", .{err});
}

fn setState(self: *Connection, state: State, window: *dvui.Window) void {
    self.state.store(state, .release);
    dvui.refresh(window, @src(), null);
}

pub fn send(self: *Connection, command: []const u8) void {
    _ = self.client.execute(command, {}) catch |err| {
        std.log.err("cannot send {s} to QEMU: {t}", .{ command, err });
        return;
    };
}
