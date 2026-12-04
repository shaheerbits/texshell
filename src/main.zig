const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub fn runChildProcess(
    allocator: Allocator,
    io: std.Io,
    stdout: *std.Io.Writer,
    input: []const u8,
) !void {
    var token_list: ArrayList([]const u8) = .empty;
    defer token_list.deinit(allocator);

    var token_iter = std.mem.tokenizeScalar(u8, input, ' ');

    while (token_iter.next()) |token| try token_list.append(allocator, token);

    const args: []const []const u8 = try token_list.toOwnedSlice(allocator);
    defer allocator.free(args);

    const process_result = try std.process.run(
        allocator,
        io,
        .{
            .argv = args,
        },
    );

    defer allocator.free(process_result.stderr);
    defer allocator.free(process_result.stdout);

    try stdout.print("{s}", .{process_result.stdout});
    try stdout.print("{s}", .{process_result.stderr});

    try stdout.print("Process terminated: {f}\n", .{process_result.term});
    try stdout.flush();
}

pub fn main(init: std.process.Init) !void {
    var stdout_buffer: [514]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;

    var stdin_buffer: [514]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(init.io, &stdin_buffer);
    const stdin = &stdin_reader.interface;

    var safe_allocator: std.heap.SafeAllocator = .init(
        std.heap.page_allocator,
        .{},
    );

    defer std.debug.assert(safe_allocator.deinit() == 0);
    const allocator = safe_allocator.allocator();

    while (true) {
        try stdout.writeAll("Texshell > ");
        try stdout.flush();

        const input = try stdin.takeDelimiter('\n') orelse break;
        const command_line = std.mem.trim(u8, input, &std.ascii.whitespace);

        if (std.mem.eql(u8, command_line, "exit")) {
            try stdout.writeAll("Goodbye!");
            try stdout.flush();
            break;
        } else {
            runChildProcess(allocator, init.io, stdout, command_line) catch |err| switch (err) {
                error.OutOfMemory => {
                    try stdout.writeAll("MemoryError: You Are Out of Memory!\n");
                    try stdout.flush();
                },
                else => {
                    try stdout.print("{any}\n", .{err});
                    try stdout.flush();
                },
            };
        }
    }
}
