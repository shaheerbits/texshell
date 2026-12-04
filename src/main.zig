const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub fn runChildProcess(
    allocator: Allocator,
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    input: []const u8,
) !void {
    var token_list: ArrayList([]const u8) = .empty;
    defer token_list.deinit(allocator);

    var token_iter = std.mem.tokenizeScalar(u8, input, ' ');

    while (token_iter.next()) |token| try token_list.append(allocator, token);

    const args: []const []const u8 = try token_list.toOwnedSlice(allocator);
    defer allocator.free(args);

    var child = try std.process.spawn(
        io,
        .{
            .argv = args,
            .stdin = .inherit,
            .stdout = .inherit,
            .stderr = .inherit,
        },
    );

    const term = try child.wait(io);

    switch (term) {
        .exited => |code| {
            if (code == 0) {
                try stdout.print("Exited with code: {}\n", .{code});
                return try stdout.flush();
            }

            try stderr.print("Exited with code: {}\n", .{code});
            try stderr.flush();
        },
        .signal => |sig| {
            try stderr.print("Killed with signal: {}\n", .{sig});
            try stderr.flush();
        },
        else => {
            try stderr.print("Terminated abnormally\n", .{});
            try stderr.flush();
        },
    }
}

pub fn reportError(stderr: *std.Io.Writer, err: anyerror) !void {
    try stderr.print("Error: {s}\n", .{@errorName(err)});
    try stderr.flush();
}

pub fn main(init: std.process.Init) !void {
    var stdin_buffer: [512]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(init.io, &stdin_buffer);
    const stdin = &stdin_reader.interface;

    var stdout_buffer: [512]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;

    var stderr_buffer: [512]u8 = undefined;
    var stderr_writer = std.Io.File.stderr().writer(init.io, &stderr_buffer);
    const stderr = &stderr_writer.interface;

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

        if (command_line.len == 0) continue;

        if (std.mem.eql(u8, command_line, "exit")) {
            try stdout.writeAll("Goodbye!\n");
            try stdout.flush();
            break;
        } else {
            runChildProcess(allocator, init.io, stdout, stderr, command_line) catch |err| {
                try reportError(stderr, err);
            };
        }
    }
}
