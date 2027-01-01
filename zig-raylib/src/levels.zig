const std = @import("std");
const LevelParser = @import("level_parser.zig");

pub const Info = struct {
    name: [:0]const u8,
    path: []const u8,
    source: []const u8,
};

pub const catalog = [_]Info{
    .{
        .name = "Level 1",
        .path = "levels/level_one.txt",
        .source = @embedFile("../levels/level_one.txt"),
    },
    .{
        .name = "Level 2",
        .path = "levels/level_two.txt",
        .source = @embedFile("../levels/level_two.txt"),
    },
    .{
        .name = "Level 3",
        .path = "levels/level_three.txt",
        .source = @embedFile("../levels/level_three.txt"),
    },
    .{
        .name = "Level 4",
        .path = "levels/level_four.txt",
        .source = @embedFile("../levels/level_four.txt"),
    },
    .{
        .name = "Level 5",
        .path = "levels/level_five.txt",
        .source = @embedFile("../levels/level_five.txt"),
    },
    .{
        .name = "Level 6",
        .path = "levels/level_six.txt",
        .source = @embedFile("../levels/level_six.txt"),
    },
    .{
        .name = "Level 7",
        .path = "levels/level_seven.txt",
        .source = @embedFile("../levels/level_seven.txt"),
    },
    .{
        .name = "Level 8",
        .path = "levels/level_eight.txt",
        .source = @embedFile("../levels/level_eight.txt"),
    },
    .{
        .name = "Level 9",
        .path = "levels/level_nine.txt",
        .source = @embedFile("../levels/level_nine.txt"),
    },
    .{
        .name = "Level 12",
        .path = "levels/level_twelve.txt",
        .source = @embedFile("../levels/level_twelve.txt"),
    },
};

pub fn load(
    gpa: std.mem.Allocator,
    io: std.Io,
    info: Info,
    width: i32,
    height: i32,
) !LevelParser.Level {
    if (try readLevelFile(gpa, io, info.path)) |text| {
        defer gpa.free(text);
        return LevelParser.parseText(gpa, width, height, text);
    }
    return LevelParser.parseText(gpa, width, height, info.source);
}

fn readLevelFile(gpa: std.mem.Allocator, io: std.Io, rel_path: []const u8) !?[]u8 {
    if (try readIfPresent(gpa, io, rel_path)) |text| return text;

    const exe_dir = std.process.executableDirPathAlloc(io, gpa) catch return null;
    defer gpa.free(exe_dir);

    const beside_exe = try std.fs.path.join(gpa, &.{ exe_dir, rel_path });
    defer gpa.free(beside_exe);
    if (try readIfPresent(gpa, io, beside_exe)) |text| return text;

    const parent_dir = std.fs.path.dirname(exe_dir) orelse return null;
    const beside_parent = try std.fs.path.join(gpa, &.{ parent_dir, rel_path });
    defer gpa.free(beside_parent);
    return try readIfPresent(gpa, io, beside_parent);
}

fn readIfPresent(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !?[]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => |e| e,
    };
}
