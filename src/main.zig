const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub fn createChildProcess(
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    args: []const []const u8,
) !void {
    var child = try std.process.spawn(
        io,
        .{ .argv = args, .stdin = .inherit, .stdout = .inherit, .stderr = .inherit },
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

pub fn getCwd(io: std.Io, path_buffer: *[std.Io.Dir.max_path_bytes]u8) ![]u8 {
    const path_length = try std.process.currentPath(io, path_buffer);
    return path_buffer[0..path_length];
}

pub fn pwd(io: std.Io, stdout: *std.Io.Writer) !void {
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    try stdout.print("{s}\n", .{try getCwd(io, &path_buffer)});
    try stdout.flush();
}

pub fn cd(io: std.Io, environ_map: *std.process.Environ.Map, args: []const []const u8) !void {
    const target_dir = if (args.len < 2)
        environ_map.get("HOME") orelse environ_map.get("USERPROFILE") orelse return error.HomeNotFound
    else
        args[1];

    try std.process.setCurrentPath(io, target_dir);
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

        var token_list: ArrayList([]const u8) = .empty;
        defer token_list.deinit(allocator);

        var token_iter = std.mem.tokenizeAny(u8, command_line, " ");

        while (token_iter.next()) |token| try token_list.append(allocator, token);
        const args: []const []const u8 = try token_list.toOwnedSlice(allocator);
        defer allocator.free(args);

        if (std.mem.eql(u8, args[0], "exit")) {
            try stdout.writeAll("Goodbye!\n");
            try stdout.flush();
            break;
        } else if (std.mem.eql(u8, args[0], "pwd")) {
            pwd(init.io, stdout) catch |err| try reportError(stderr, err);
        } else if (std.mem.eql(u8, args[0], "cd")) {
            cd(init.io, init.environ_map, args) catch |err| try reportError(stderr, err);
        } else {
            createChildProcess(
                init.io,
                stdout,
                stderr,
                args,
            ) catch |err| {
                try reportError(stderr, err);
            };
        }
    }
}
