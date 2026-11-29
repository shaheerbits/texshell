const std = @import("std");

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
    // const allocator = safe.allocator();

    // REPL
    while (true) {
        try w.writeAll("Texshell > ");
        try w.flush();

        const input = try r.takeDelimiter('\n') orelse break;
        const trimmed_input = std.mem.trim(u8, input, &std.ascii.whitespace);

        try w.print("You entered: {s}\n", .{trimmed_input});
        try w.flush();
    }
}
