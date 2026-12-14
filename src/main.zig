const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const State = enum {
    normal,
    single_quote,
    double_quote,
};

const Command = struct {
    args: []const []const u8,
    stdin_file: ?[]const u8 = null,
    stdout_file: ?[]const u8 = null,
    append_stdout: bool = false,
};

pub fn parseArguments(allocator: Allocator, command_line: []const u8) ![][]const u8 {
    var args: ArrayList([]const u8) = .empty;
    errdefer {
        for (args.items) |arg| allocator.free(arg);
        args.deinit(allocator);
    }

    var current_token: ArrayList(u8) = .empty;
    defer current_token.deinit(allocator);

    var state: State = .normal;
    var in_token = false;
    var i: usize = 0;

    while (i < command_line.len) : (i += 1) {
        const c = command_line[i];

        switch (state) {
            .normal => {
                if (std.ascii.isWhitespace(c)) {
                    if (in_token) {
                        try args.append(allocator, try current_token.toOwnedSlice(allocator));
                        in_token = false;
                    }
                } else if (c == '\'') {
                    state = .single_quote;
                    in_token = true;
                } else if (c == '"') {
                    state = .double_quote;
                    in_token = true;
                } else if (c == '\\') {
                    in_token = true;
                    if (i + 1 < command_line.len) {
                        i += 1;
                        try current_token.append(allocator, command_line[i]);
                    }
                } else {
                    in_token = true;
                    try current_token.append(allocator, c);
                }
            },

            .single_quote => {
                if (c == '\'') {
                    state = .normal;
                } else {
                    try current_token.append(allocator, c);
                }
            },

            .double_quote => {
                if (c == '"') {
                    state = .normal;
                } else if (c == '\\' and i + 1 < command_line.len) {
                    const next_c = command_line[i + 1];

                    if (next_c == '\\' or next_c == '"' or next_c == '$') {
                        i += 1;
                        try current_token.append(allocator, next_c);
                    } else {
                        try current_token.append(allocator, c);
                    }
                } else {
                    try current_token.append(allocator, c);
                }
            },
        }
    }

    if (state != .normal) return error.UnclosedQuote;
    if (in_token) try args.append(allocator, try current_token.toOwnedSlice(allocator));

    return args.toOwnedSlice(allocator);
}

pub fn parseCommand(allocator: Allocator, args: []const []const u8) !Command {
    var command_args = ArrayList([]const u8).empty;
    errdefer command_args.deinit(allocator);

    var i: usize = 0;
    var stdout_file: ?[]const u8 = null;

    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], ">")) {
            if (i + 1 < args.len) {
                i += 1;
                stdout_file = args[i];
            } else {
                return error.MissingFileSpecification;
            }
        } else {
            try command_args.append(allocator, args[i]);
        }
    }

    return Command{
        .args = try command_args.toOwnedSlice(allocator),
        .stdout_file = stdout_file,
    };
}

pub fn createChildProcess(
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    command: Command,
    stdout_file: ?std.Io.File,
) !void {
    var child = try std.process.spawn(
        io,
        .{
            .argv = command.args,
            .stdin = .inherit,
            .stdout = if (stdout_file) |file| .{ .file = file } else .inherit,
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

        const args = parseArguments(allocator, command_line) catch |err| {
            try reportError(stderr, err);
            continue;
        };

        defer {
            for (args) |arg| allocator.free(arg);
            allocator.free(args);
        }

        const command = parseCommand(allocator, args) catch |err| {
            try reportError(stderr, err);
            continue;
        };

        defer allocator.free(command.args);

        if (command.args.len == 0) continue;

        var out_file: ?std.Io.File = null;
        defer if (out_file) |file| file.close(init.io);

        var file_buffer: [1024]u8 = undefined;
        var file_writer: std.Io.File.Writer = undefined;
        var target_stdout: *std.Io.Writer = stdout;

        if (command.stdout_file) |filename| {
            out_file = std.Io.Dir.cwd().createFile(
                init.io,
                filename,
                .{ .truncate = !command.append_stdout },
            ) catch |err| {
                try reportError(stderr, err);
                continue;
            };

            file_writer = out_file.?.writer(init.io, &file_buffer);
            target_stdout = &file_writer.interface;
        }

        if (std.mem.eql(u8, command.args[0], "exit")) {
            try stdout.writeAll("Goodbye!\n");
            try stdout.flush();
            break;
        } else if (std.mem.eql(u8, command.args[0], "pwd")) {
            pwd(init.io, target_stdout) catch |err| try reportError(stderr, err);
        } else if (std.mem.eql(u8, command.args[0], "cd")) {
            cd(init.io, init.environ_map, command.args) catch |err| try reportError(stderr, err);
        } else {
            createChildProcess(
                init.io,
                stdout,
                stderr,
                command,
                out_file,
            ) catch |err| {
                try reportError(stderr, err);
            };
        }
    }
}
