const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub fn runChildProcess(allocator: Allocator, io: std.Io, w: *std.Io.Writer, input: []const u8) !void {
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

    try w.print("{s}", .{result.stdout});
    try w.flush();
}

pub fn main(init: std.process.Init) !void {
    // Writer decl
    var wbuffer: [514]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &wbuffer);
    const w = &writer.interface;

    // Reader decl
    var rbuffer: [514]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &rbuffer);
    const r = &reader.interface;

    // Safe allocator to use later
    var safe: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{});
    defer std.debug.assert(safe.deinit() == 0);
    const allocator = safe.allocator();

    // REPL
    while (true) {
        try w.writeAll("Texshell > ");
        try w.flush();

        const input = try r.takeDelimiter('\n') orelse break;
        const trimmed_input = std.mem.trim(u8, input, &std.ascii.whitespace);

        if (std.mem.eql(u8, trimmed_input, "exit")) {
            try w.writeAll("Goodbye!");
            try w.flush();
            break;
        } else {
            runChildProcess(allocator, init.io, w, trimmed_input) catch |err| {
                std.debug.print("Error occured: {any}\n", .{err});
            };
        }
    }
}
