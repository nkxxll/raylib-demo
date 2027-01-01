const std = @import("std");
const levels = @import("levels.zig");
const rl = @import("raylib.zig");

const Field = enum {
    blank,
    ball,
    hole,
    obstacle,
    worm_hole,
    wind_right,
    wind_left,
    wind_up,
    wind_down,
    mover_h,
    mover_v,
    bumper,
    gravity,
    sand,
    water,
    chain_pole,
    gate,
};

pub const ParseLevelError = error{
    NoBallFound,
    NoHoleFound,
    MultipleBalls,
    MultipleHoles,
    OutOfMemory,
    WrongNumberOfWormHole,
    UnexpectedChar,
    InvalidLevelSize,
};

pub const grid_width = 64;
pub const grid_height = 36;

pub const WormHoles = struct {
    entry: rl.Vector2,
    exit: rl.Vector2,
};

pub const WindDir = enum { right, left, up, down };

pub const WindTile = struct {
    tile: rl.Vector2,
    dir: WindDir,
};

pub const MoverAxis = enum { horizontal, vertical };

pub const Mover = struct {
    origin: rl.Vector2,
    axis: MoverAxis,
};

pub const Level = struct {
    ball: rl.Vector2,
    hole: rl.Vector2,
    obstacles: []rl.Vector2,
    worm_holes: ?WormHoles,
    wind: []WindTile,
    movers: []Mover,
    bumpers: []rl.Vector2,
    gravity_wells: []rl.Vector2,
    sand: []rl.Vector2,
    water: []rl.Vector2,
    chain_poles: []rl.Vector2,
    gates: []rl.Vector2,
    gpa: std.mem.Allocator,

    pub fn deinit(self: *Level) void {
        self.gpa.free(self.obstacles);
        self.gpa.free(self.wind);
        self.gpa.free(self.movers);
        self.gpa.free(self.bumpers);
        self.gpa.free(self.gravity_wells);
        self.gpa.free(self.sand);
        self.gpa.free(self.water);
        self.gpa.free(self.chain_poles);
        self.gpa.free(self.gates);
        self.* = undefined;
    }
};

pub fn parseText(gpa: std.mem.Allocator, window_width: i32, window_height: i32, text: []const u8) ParseLevelError!Level {
    const board = try parseGrid(gpa, text);
    defer gpa.free(board);

    const ball = try findUnique(board, .ball, window_width, window_height, error.NoBallFound, error.MultipleBalls);
    const hole = try findUnique(board, .hole, window_width, window_height, error.NoHoleFound, error.MultipleHoles);
    const obstacles = try findObstacles(gpa, board, window_width, window_height);
    errdefer gpa.free(obstacles);
    const worm_holes = try findWormHoles(board, window_width, window_height);
    const wind = try findWind(gpa, board, window_width, window_height);
    errdefer gpa.free(wind);
    const movers = try findMovers(gpa, board, window_width, window_height);
    errdefer gpa.free(movers);
    const bumpers = try findCenters(gpa, board, .bumper, window_width, window_height);
    errdefer gpa.free(bumpers);
    const gravity_wells = try findCenters(gpa, board, .gravity, window_width, window_height);
    errdefer gpa.free(gravity_wells);
    const sand = try findTiles(gpa, board, .sand, window_width, window_height);
    errdefer gpa.free(sand);
    const water = try findTiles(gpa, board, .water, window_width, window_height);
    errdefer gpa.free(water);
    const chain_poles = try findCenters(gpa, board, .chain_pole, window_width, window_height);
    errdefer gpa.free(chain_poles);
    const gates = try findTiles(gpa, board, .gate, window_width, window_height);
    errdefer gpa.free(gates);

    return .{
        .ball = ball,
        .hole = hole,
        .obstacles = obstacles,
        .worm_holes = worm_holes,
        .wind = wind,
        .movers = movers,
        .bumpers = bumpers,
        .gravity_wells = gravity_wells,
        .sand = sand,
        .water = water,
        .chain_poles = chain_poles,
        .gates = gates,
        .gpa = gpa,
    };
}

pub fn parseFile(
    gpa: std.mem.Allocator,
    io: std.Io,
    window_width: i32,
    window_height: i32,
    path: []const u8,
) !Level {
    const text = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 * 1024));
    defer gpa.free(text);
    return parseText(gpa, window_width, window_height, text);
}

fn parseGrid(gpa: std.mem.Allocator, text: []const u8) ParseLevelError![]Field {
    const fields = try gpa.alloc(Field, grid_width * grid_height);
    errdefer gpa.free(fields);

    var row: usize = 0;
    var col: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const char = text[i];
        if (char == '\r') continue;
        if (char == '\n') {
            if (col != grid_width) return error.InvalidLevelSize;
            row += 1;
            col = 0;
            continue;
        }
        if (row >= grid_height or col >= grid_width) return error.InvalidLevelSize;
        fields[row * grid_width + col] = try fieldFromChar(char);
        col += 1;
    }

    if (col == grid_width) {
        row += 1;
        col = 0;
    }
    if (row != grid_height or col != 0) return error.InvalidLevelSize;
    return fields;
}

fn fieldFromChar(char: u8) ParseLevelError!Field {
    return switch (char) {
        '.' => .blank,
        'x' => .hole,
        '#' => .obstacle,
        '*' => .ball,
        'o' => .worm_hole,
        '>' => .wind_right,
        '<' => .wind_left,
        '^' => .wind_up,
        '_' => .wind_down,
        'h' => .mover_h,
        'k' => .mover_v,
        'b' => .bumper,
        'g' => .gravity,
        's' => .sand,
        'w' => .water,
        'c' => .chain_pole,
        'd' => .gate,
        else => error.UnexpectedChar,
    };
}

fn findUnique(
    board: []const Field,
    target: Field,
    window_width: i32,
    window_height: i32,
    missing: ParseLevelError,
    duplicate: ParseLevelError,
) ParseLevelError!rl.Vector2 {
    var found: ?rl.Vector2 = null;
    for (board, 0..) |field, index| {
        if (field != target) continue;
        if (found != null) return duplicate;
        found = translateIndexToWindowPos(index, window_width, window_height, false);
    }
    return found orelse missing;
}

fn findWormHoles(board: []const Field, window_width: i32, window_height: i32) ParseLevelError!?WormHoles {
    var entry: ?rl.Vector2 = null;
    var exit: ?rl.Vector2 = null;
    var count: usize = 0;
    for (board, 0..) |field, index| {
        if (field != .worm_hole) continue;
        count += 1;
        if (count == 1) {
            entry = translateIndexToWindowPos(index, window_width, window_height, false);
        } else if (count == 2) {
            exit = translateIndexToWindowPos(index, window_width, window_height, false);
        } else {
            return error.WrongNumberOfWormHole;
        }
    }
    if (count == 0) return null;
    if (count != 2) return error.WrongNumberOfWormHole;
    return .{ .entry = entry.?, .exit = exit.? };
}

fn findObstacles(
    gpa: std.mem.Allocator,
    board: []const Field,
    window_width: i32,
    window_height: i32,
) ParseLevelError![]rl.Vector2 {
    var obstacle_list = try std.ArrayList(rl.Vector2).initCapacity(gpa, 16);
    errdefer obstacle_list.deinit(gpa);
    for (board, 0..) |field, index| {
        if (field != .obstacle) continue;
        try obstacle_list.append(gpa, translateIndexToWindowPos(index, window_width, window_height, true));
    }
    return try obstacle_list.toOwnedSlice(gpa);
}

fn findWind(
    gpa: std.mem.Allocator,
    board: []const Field,
    window_width: i32,
    window_height: i32,
) ParseLevelError![]WindTile {
    var list = try std.ArrayList(WindTile).initCapacity(gpa, 16);
    errdefer list.deinit(gpa);
    for (board, 0..) |field, index| {
        const dir: WindDir = switch (field) {
            .wind_right => .right,
            .wind_left => .left,
            .wind_up => .up,
            .wind_down => .down,
            else => continue,
        };
        try list.append(gpa, .{
            .tile = translateIndexToWindowPos(index, window_width, window_height, true),
            .dir = dir,
        });
    }
    return try list.toOwnedSlice(gpa);
}

fn findMovers(
    gpa: std.mem.Allocator,
    board: []const Field,
    window_width: i32,
    window_height: i32,
) ParseLevelError![]Mover {
    var list = try std.ArrayList(Mover).initCapacity(gpa, 8);
    errdefer list.deinit(gpa);
    for (board, 0..) |field, index| {
        const axis: MoverAxis = switch (field) {
            .mover_h => .horizontal,
            .mover_v => .vertical,
            else => continue,
        };
        try list.append(gpa, .{
            .origin = translateIndexToWindowPos(index, window_width, window_height, true),
            .axis = axis,
        });
    }
    return try list.toOwnedSlice(gpa);
}

fn findCenters(
    gpa: std.mem.Allocator,
    board: []const Field,
    target: Field,
    window_width: i32,
    window_height: i32,
) ParseLevelError![]rl.Vector2 {
    var list = try std.ArrayList(rl.Vector2).initCapacity(gpa, 8);
    errdefer list.deinit(gpa);
    for (board, 0..) |field, index| {
        if (field != target) continue;
        try list.append(gpa, translateIndexToWindowPos(index, window_width, window_height, false));
    }
    return try list.toOwnedSlice(gpa);
}

fn findTiles(
    gpa: std.mem.Allocator,
    board: []const Field,
    target: Field,
    window_width: i32,
    window_height: i32,
) ParseLevelError![]rl.Vector2 {
    var list = try std.ArrayList(rl.Vector2).initCapacity(gpa, 16);
    errdefer list.deinit(gpa);
    for (board, 0..) |field, index| {
        if (field != target) continue;
        try list.append(gpa, translateIndexToWindowPos(index, window_width, window_height, true));
    }
    return try list.toOwnedSlice(gpa);
}

pub fn cellWidth(window_width: i32) f32 {
    return @as(f32, @floatFromInt(window_width)) / @as(f32, @floatFromInt(grid_width));
}

pub fn cellHeight(window_height: i32) f32 {
    return @as(f32, @floatFromInt(window_height)) / @as(f32, @floatFromInt(grid_height));
}

pub fn translateIndexToWindowPos(index: usize, window_width: i32, window_height: i32, for_rect: bool) rl.Vector2 {
    const cell_width = cellWidth(window_width);
    const cell_height = cellHeight(window_height);
    const row = index / grid_width;
    const column = index % grid_width;
    if (for_rect) {
        return .{
            .x = @as(f32, @floatFromInt(column)) * cell_width,
            .y = @as(f32, @floatFromInt(row)) * cell_height,
        };
    }
    return .{
        .x = @as(f32, @floatFromInt(column)) * cell_width + cell_width / 2,
        .y = @as(f32, @floatFromInt(row)) * cell_height + cell_height / 2,
    };
}

fn expectLevelBasics(level: Level, obstacle_count: usize, has_worm_holes: bool) !void {
    try std.testing.expect(level.obstacles.len == obstacle_count);
    try std.testing.expectEqual(has_worm_holes, level.worm_holes != null);
    try std.testing.expectEqual(@as(usize, 0), level.wind.len);
    try std.testing.expectEqual(@as(usize, 0), level.movers.len);
    try std.testing.expectEqual(@as(usize, 0), level.bumpers.len);
    try std.testing.expectEqual(@as(usize, 0), level.gravity_wells.len);
    try std.testing.expectEqual(@as(usize, 0), level.sand.len);
    try std.testing.expectEqual(@as(usize, 0), level.water.len);
    try std.testing.expectEqual(@as(usize, 0), level.chain_poles.len);
    try std.testing.expectEqual(@as(usize, 0), level.gates.len);
}

test "parse level one ball and hole" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[0].source);
    defer level.deinit();

    try expectLevelBasics(level, 0, false);
    try std.testing.expectApproxEqAbs(@as(f32, 87.5), level.ball.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 87.5), level.ball.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 1512.5), level.hole.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 812.5), level.hole.y, 0.01);
}

test "parse level two obstacles" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[1].source);
    defer level.deinit();
    try std.testing.expect(level.obstacles.len > 0);
    try std.testing.expect(level.worm_holes == null);
}

test "parse level three wormholes" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[2].source);
    defer level.deinit();
    try std.testing.expect(level.obstacles.len > 0);
    try std.testing.expect(level.worm_holes != null);
}

test "parse level four sand and water" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[3].source);
    defer level.deinit();
    try std.testing.expect(level.sand.len > 0);
    try std.testing.expect(level.water.len > 0);
}

test "parse level five gravity wells" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[4].source);
    defer level.deinit();
    try std.testing.expect(level.obstacles.len > 0);
    try std.testing.expectEqual(@as(usize, 1), level.gravity_wells.len);
}

test "parse level six bumpers" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[5].source);
    defer level.deinit();
    try std.testing.expect(level.bumpers.len >= 4);
}

test "parse level seven moving walls" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[6].source);
    defer level.deinit();
    try std.testing.expect(level.movers.len > 0);
}

test "parse level eight wind lanes" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[7].source);
    defer level.deinit();
    try std.testing.expect(level.wind.len > 0);
}

test "parse level nine chain chomps" {
    const gpa = std.testing.allocator;
    var level = try parseText(gpa, 1600, 900, levels.catalog[8].source);
    defer level.deinit();
    try std.testing.expect(level.chain_poles.len > 0);
    try std.testing.expect(level.obstacles.len > 0);
}

test "parse level twelve timed gates" {
    const gpa = std.testing.allocator;
    const source = blk: {
        for (levels.catalog) |entry| {
            if (std.mem.eql(u8, entry.name, "Level 12")) break :blk entry.source;
        }
        break :blk levels.catalog[levels.catalog.len - 1].source;
    };
    var level = try parseText(gpa, 1600, 900, source);
    defer level.deinit();
    try std.testing.expect(level.gates.len > 0);
    try std.testing.expect(level.obstacles.len > 0);
}

fn blankGrid(buf: *[grid_height * (grid_width + 1)]u8) []u8 {
    var row: usize = 0;
    while (row < grid_height) : (row += 1) {
        const start = row * (grid_width + 1);
        @memset(buf[start .. start + grid_width], '.');
        buf[start + grid_width] = '\n';
    }
    return buf;
}

test "reject missing ball" {
    const gpa = std.testing.allocator;
    var buf: [grid_height * (grid_width + 1)]u8 = undefined;
    const text = blankGrid(&buf);
    text[0] = 'x';
    try std.testing.expectError(error.NoBallFound, parseText(gpa, 1600, 900, text));
}

test "reject missing hole" {
    const gpa = std.testing.allocator;
    var buf: [grid_height * (grid_width + 1)]u8 = undefined;
    const text = blankGrid(&buf);
    text[0] = '*';
    try std.testing.expectError(error.NoHoleFound, parseText(gpa, 1600, 900, text));
}

test "reject unexpected character" {
    const gpa = std.testing.allocator;
    var buf: [grid_height * (grid_width + 1)]u8 = undefined;
    const text = blankGrid(&buf);
    text[0] = '*';
    text[1] = 'x';
    text[2] = '?';
    try std.testing.expectError(error.UnexpectedChar, parseText(gpa, 1600, 900, text));
}

test "reject a single wormhole" {
    const gpa = std.testing.allocator;
    var buf: [grid_height * (grid_width + 1)]u8 = undefined;
    const text = blankGrid(&buf);
    text[0] = '*';
    text[1] = 'x';
    text[2] = 'o';
    try std.testing.expectError(error.WrongNumberOfWormHole, parseText(gpa, 1600, 900, text));
}

test "reject three wormholes" {
    const gpa = std.testing.allocator;
    var buf: [grid_height * (grid_width + 1)]u8 = undefined;
    const text = blankGrid(&buf);
    text[0] = '*';
    text[1] = 'x';
    text[2] = 'o';
    text[3] = 'o';
    text[4] = 'o';
    try std.testing.expectError(error.WrongNumberOfWormHole, parseText(gpa, 1600, 900, text));
}

test "reject short level" {
    const gpa = std.testing.allocator;
    try std.testing.expectError(error.InvalidLevelSize, parseText(gpa, 1600, 900, "*x\n"));
}
