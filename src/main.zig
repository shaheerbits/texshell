const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub fn runChildProcess(allocator: Allocator, io: std.Io, zout: *std.Io.Writer, input: []const u8) !void {
    var token_list: ArrayList([]const u8) = .empty;
    defer token_list.deinit(allocator);

    var token_iter = std.mem.tokenizeScalar(u8, input, ' ');

    while (token_iter.next()) |token| try token_list.append(allocator, token);

    const args: []const []const u8 = try token_list.toOwnedSlice(allocator);
    defer allocator.free(args);

    const result = try std.process.run(
        allocator,
        io,
        .{ .argv = args },
    );

    defer allocator.free(result.stderr);
    defer allocator.free(result.stdout);

    try zout.print("{s}", .{result.stdout});
    try zout.flush();
}

pub fn main(init: std.process.Init) !void {
    var writer_buffer: [514]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &writer_buffer);
    const zout = &writer.interface;

    var rbuffer: [514]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &rbuffer);
    const r = &reader.interface;

    var safe: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{});
    defer std.debug.assert(safe.deinit() == 0);
    const allocator = safe.allocator();

    while (true) {
        try zout.writeAll("Texshell > ");
        try zout.flush();

        const input = try r.takeDelimiter('\n') orelse break;
        const trimmed_input = std.mem.trim(u8, input, &std.ascii.whitespace);

        if (std.mem.eql(u8, trimmed_input, "exit")) {
            try zout.writeAll("Goodbye!");
            try zout.flush();
            break;
        } else {
            runChildProcess(allocator, init.io, zout, trimmed_input) catch |err| switch (err) {
                .OutOfMemory => {
                    try zout.writeAll("MemoryError: You Are Out of Memory!");
                    try zout.flush();
                    break;
                },
                else => {
                    try zout.print("{any}", .{err});
                    try zout.flush();
                    break;
                },
            };
        }
    }
}
