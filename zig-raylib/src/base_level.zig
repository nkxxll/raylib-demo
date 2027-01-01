const std = @import("std");
const Action = @import("app_state.zig").Action;
const LevelParser = @import("level_parser.zig");
const levels = @import("levels.zig");
const Graphics = @import("graphics.zig").Graphics;
const rl = @import("raylib.zig");

const SAMPLE_SIZE = 10.0;
const STOP_SPEED = 0.35;
const FRICTION = 0.8;
const WIND_ACCEL = 1.6;
const MOVER_AMPLITUDE_CELLS = 3.5;
const MOVER_SPEED = 1.7;
const BUMPER_BOOST = 1.45;
const GRAVITY_RADIUS_CELLS = 9.0;
const GRAVITY_ACCEL = 4.2;
const SAND_FRICTION = 0.45;

pub const BaseLevel = struct {
    gpa: std.mem.Allocator,
    level: LevelParser.Level,
    ball_start: rl.Vector2,
    golf_ball: rl.Vector2,
    golf_ball_velocity: rl.Vector2,
    hole_pos: rl.Vector2,
    width: i32,
    height: i32,
    drag_start_pos: ?rl.Vector2,
    count: usize,
    golf_radius: f32,
    hole_radius: f32,
    cell_width: f32,
    cell_height: f32,
    worm_hole_radius: f32,
    worm_hole_jump: bool,
    mover_pos: []rl.Vector2,
    bumper_radius: f32,
    rolling: bool,
    shot_origin: rl.Vector2,

    const Self = @This();

    pub fn init(
        gpa: std.mem.Allocator,
        io: std.Io,
        width: i32,
        height: i32,
        info: levels.Info,
    ) !Self {
        const cell_width = LevelParser.cellWidth(width);
        const level = try levels.load(gpa, io, info, width, height);
        const radius = cell_width / 2 - 4;
        const mover_pos = try gpa.alloc(rl.Vector2, level.movers.len);
        errdefer gpa.free(mover_pos);
        for (level.movers, mover_pos) |mover, *pos| pos.* = mover.origin;
        return .{
            .gpa = gpa,
            .level = level,
            .ball_start = level.ball,
            .golf_ball = level.ball,
            .golf_ball_velocity = .{ .x = 0, .y = 0 },
            .hole_pos = level.hole,
            .width = width,
            .height = height,
            .drag_start_pos = null,
            .count = 0,
            .golf_radius = radius,
            .hole_radius = radius,
            .cell_width = cell_width,
            .cell_height = LevelParser.cellHeight(height),
            .worm_hole_radius = radius,
            .worm_hole_jump = false,
            .mover_pos = mover_pos,
            .bumper_radius = cell_width * 0.55,
            .rolling = false,
            .shot_origin = level.ball,
        };
    }

    pub fn tick(self: *Self) Action {
        self.handleInput();
        self.updateMovers();

        const speed = velocityLength(self.golf_ball_velocity);
        if (speed > SAMPLE_SIZE) {
            const steps: usize = @intFromFloat(@ceil(speed / SAMPLE_SIZE));
            var step_velocity = rl.Vector2{
                .x = self.golf_ball_velocity.x / @as(f32, @floatFromInt(steps)),
                .y = self.golf_ball_velocity.y / @as(f32, @floatFromInt(steps)),
            };
            for (0..steps) |_| {
                step_velocity = self.tickSubstep(step_velocity);
            }
            self.golf_ball_velocity = .{
                .x = step_velocity.x * @as(f32, @floatFromInt(steps)),
                .y = step_velocity.y * @as(f32, @floatFromInt(steps)),
            };
        } else {
            self.golf_ball_velocity = self.tickSubstep(self.golf_ball_velocity);
        }
        self.golf_ball_velocity = self.applyWind(self.golf_ball_velocity);
        self.golf_ball_velocity = self.applyGravity(self.golf_ball_velocity);

        if (self.finishTick()) return .menu;
        return .stay;
    }

    fn handleInput(self: *Self) void {
        self.width = rl.GetScreenWidth();
        self.height = rl.GetScreenHeight();
        self.cell_width = LevelParser.cellWidth(self.width);
        self.cell_height = LevelParser.cellHeight(self.height);

        if (rl.IsMouseButtonPressed(rl.MOUSE_BUTTON_LEFT) and self.canShoot()) {
            self.drag_start_pos = rl.GetMousePosition();
        }

        if (rl.IsMouseButtonReleased(rl.MOUSE_BUTTON_LEFT)) {
            const mouse = rl.GetMousePosition();
            if (self.drag_start_pos) |drag| {
                if (self.canShoot()) {
                    self.shot_origin = self.golf_ball;
                    self.golf_ball_velocity = .{ .x = drag.x - mouse.x, .y = drag.y - mouse.y };
                    self.count += 1;
                    self.rolling = true;
                }
                self.drag_start_pos = null;
            }
        }
    }

    fn canShoot(self: *const Self) bool {
        return velocityLength(self.golf_ball_velocity) <= STOP_SPEED;
    }

    fn tickSubstep(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        self.golf_ball.x += v.x;
        self.golf_ball.y += v.y;
        self.wormHoleJump();
        v = self.wallCollision(v);
        v = self.obstacleCollision(v);
        v = self.moverCollision(v);
        v = self.bumperCollision(v);
        return v;
    }

    fn updateMovers(self: *Self) void {
        const wave = @sin(@as(f32, @floatCast(rl.GetTime())) * MOVER_SPEED);
        for (self.level.movers, self.mover_pos) |mover, *pos| {
            pos.* = mover.origin;
            const travel = switch (mover.axis) {
                .horizontal => self.cell_width * MOVER_AMPLITUDE_CELLS,
                .vertical => self.cell_height * MOVER_AMPLITUDE_CELLS,
            };
            switch (mover.axis) {
                .horizontal => pos.x += wave * travel,
                .vertical => pos.y += wave * travel,
            }
        }
    }

    fn moverCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        for (self.mover_pos) |mover| {
            const rect = rl.Rectangle{
                .x = mover.x,
                .y = mover.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (!rl.CheckCollisionCircleRec(self.golf_ball, self.golf_radius, rect)) continue;
            const rect_center = rl.Vector2{
                .x = rect.x + rect.width / 2.0,
                .y = rect.y + rect.height / 2.0,
            };
            const dx = self.golf_ball.x - rect_center.x;
            const dy = self.golf_ball.y - rect_center.y;
            const overlap_x = rect.width / 2.0 + self.golf_radius - @abs(dx);
            const overlap_y = rect.height / 2.0 + self.golf_radius - @abs(dy);
            if (overlap_x < overlap_y) {
                const direction: f32 = if (dx < 0.0) -1.0 else 1.0;
                self.golf_ball.x += overlap_x * direction;
                if (v.x * direction < 0.0) v.x = -v.x;
            } else {
                const direction: f32 = if (dy < 0.0) -1.0 else 1.0;
                self.golf_ball.y += overlap_y * direction;
                if (v.y * direction < 0.0) v.y = -v.y;
            }
        }
        return v;
    }

    fn wormHoleJump(self: *Self) void {
        const worm_holes = self.level.worm_holes orelse return;
        if (!self.worm_hole_jump) {
            if (rl.CheckCollisionCircles(self.golf_ball, self.golf_radius, worm_holes.entry, self.worm_hole_radius)) {
                self.golf_ball = worm_holes.exit;
                self.worm_hole_jump = true;
                return;
            }
            if (rl.CheckCollisionCircles(self.golf_ball, self.golf_radius, worm_holes.exit, self.worm_hole_radius)) {
                self.golf_ball = worm_holes.entry;
                self.worm_hole_jump = true;
            }
            return;
        }

        const touching_entry = rl.CheckCollisionCircles(self.golf_ball, self.golf_radius, worm_holes.entry, self.worm_hole_radius);
        const touching_exit = rl.CheckCollisionCircles(self.golf_ball, self.golf_radius, worm_holes.exit, self.worm_hole_radius);
        if (!touching_entry and !touching_exit) self.worm_hole_jump = false;
    }

    fn finishTick(self: *Self) bool {
        if (self.overlapsTiles(self.level.water)) {
            self.golf_ball = self.shot_origin;
            self.golf_ball_velocity = .{ .x = 0, .y = 0 };
            self.drag_start_pos = null;
            self.rolling = false;
            return false;
        }
        const friction: f32 = if (self.overlapsTiles(self.level.sand)) SAND_FRICTION else FRICTION;
        self.golf_ball_velocity.x *= friction;
        self.golf_ball_velocity.y *= friction;
        if (velocityLength(self.golf_ball_velocity) <= STOP_SPEED) {
            self.golf_ball_velocity = .{ .x = 0, .y = 0 };
            self.rolling = false;
        }
        if (!circlesOverlap(self.hole_pos, self.hole_radius, self.golf_ball, self.golf_radius)) return false;
        self.golf_ball = self.ball_start;
        self.golf_ball_velocity = .{ .x = 0, .y = 0 };
        self.count = 0;
        self.drag_start_pos = null;
        self.rolling = false;
        self.shot_origin = self.ball_start;
        return true;
    }

    fn applyWind(self: *const Self, velocity: rl.Vector2) rl.Vector2 {
        if (velocityLength(velocity) <= STOP_SPEED) return velocity;
        var v = velocity;
        var pushed = false;
        for (self.level.wind) |lane| {
            const rect = rl.Rectangle{
                .x = lane.tile.x,
                .y = lane.tile.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (!rl.CheckCollisionCircleRec(self.golf_ball, self.golf_radius, rect)) continue;
            pushed = true;
            switch (lane.dir) {
                .right => v.x += WIND_ACCEL,
                .left => v.x -= WIND_ACCEL,
                .up => v.y -= WIND_ACCEL,
                .down => v.y += WIND_ACCEL,
            }
            break;
        }
        if (!pushed) return velocity;
        return v;
    }

    fn applyGravity(self: *const Self, velocity: rl.Vector2) rl.Vector2 {
        if (!self.rolling) return velocity;
        var v = velocity;
        const radius = self.cell_width * GRAVITY_RADIUS_CELLS;
        for (self.level.gravity_wells) |well| {
            const dx = well.x - self.golf_ball.x;
            const dy = well.y - self.golf_ball.y;
            const dist = @sqrt(dx * dx + dy * dy);
            if (dist < 1.0 or dist > radius) continue;
            const falloff = 1.0 - dist / radius;
            const accel = GRAVITY_ACCEL * falloff;
            v.x += dx / dist * accel;
            v.y += dy / dist * accel;
        }
        return v;
    }

    fn overlapsTiles(self: *const Self, tiles: []const rl.Vector2) bool {
        for (tiles) |tile| {
            const rect = rl.Rectangle{
                .x = tile.x,
                .y = tile.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (rl.CheckCollisionCircleRec(self.golf_ball, self.golf_radius, rect)) return true;
        }
        return false;
    }

    fn wallCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        const max_x = @as(f32, @floatFromInt(self.width)) - self.golf_radius;
        const max_y = @as(f32, @floatFromInt(self.height)) - self.golf_radius;

        if (self.golf_ball.x > max_x) {
            self.golf_ball.x = max_x;
            if (v.x > 0) v.x = -v.x;
        }
        if (self.golf_ball.x < self.golf_radius) {
            self.golf_ball.x = self.golf_radius;
            if (v.x < 0) v.x = -v.x;
        }
        if (self.golf_ball.y > max_y) {
            self.golf_ball.y = max_y;
            if (v.y > 0) v.y = -v.y;
        }
        if (self.golf_ball.y < self.golf_radius) {
            self.golf_ball.y = self.golf_radius;
            if (v.y < 0) v.y = -v.y;
        }
        return v;
    }

    fn obstacleCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        for (self.level.obstacles) |obstacle| {
            const rect = rl.Rectangle{
                .x = obstacle.x,
                .y = obstacle.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (!rl.CheckCollisionCircleRec(self.golf_ball, self.golf_radius, rect)) continue;

            const rect_center = rl.Vector2{
                .x = rect.x + rect.width / 2.0,
                .y = rect.y + rect.height / 2.0,
            };
            const dx = self.golf_ball.x - rect_center.x;
            const dy = self.golf_ball.y - rect_center.y;
            const overlap_x = rect.width / 2.0 + self.golf_radius - @abs(dx);
            const overlap_y = rect.height / 2.0 + self.golf_radius - @abs(dy);

            if (overlap_x < overlap_y) {
                const direction: f32 = if (dx < 0.0) -1.0 else 1.0;
                self.golf_ball.x += overlap_x * direction;
                if (v.x * direction < 0.0) v.x = -v.x;
            } else {
                const direction: f32 = if (dy < 0.0) -1.0 else 1.0;
                self.golf_ball.y += overlap_y * direction;
                if (v.y * direction < 0.0) v.y = -v.y;
            }
        }
        return v;
    }

    fn bumperCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        for (self.level.bumpers) |bumper| {
            if (!rl.CheckCollisionCircles(self.golf_ball, self.golf_radius, bumper, self.bumper_radius)) continue;
            var dx = self.golf_ball.x - bumper.x;
            var dy = self.golf_ball.y - bumper.y;
            var dist = @sqrt(dx * dx + dy * dy);
            if (dist < 0.001) {
                dx = 1;
                dy = 0;
                dist = 1;
            }
            const nx = dx / dist;
            const ny = dy / dist;
            const min_dist = self.golf_radius + self.bumper_radius;
            self.golf_ball.x = bumper.x + nx * min_dist;
            self.golf_ball.y = bumper.y + ny * min_dist;
            const closing = v.x * nx + v.y * ny;
            if (closing < 0) {
                v.x -= 2 * closing * nx;
                v.y -= 2 * closing * ny;
                v.x *= BUMPER_BOOST;
                v.y *= BUMPER_BOOST;
            }
        }
        return v;
    }

    pub fn draw(self: *const Self, graphics: *const Graphics) void {
        rl.ClearBackground(rl.GREEN);
        self.drawGrass(graphics);
        self.drawWind(graphics);
        self.drawTiles(graphics.sand, self.level.sand);
        self.drawTiles(graphics.water, self.level.water);
        self.drawObstacles(graphics);
        self.drawMovers(graphics);
        self.drawBumpers(graphics);
        self.drawWormHoles(graphics);
        self.drawGravityWells(graphics);
        self.drawHole(graphics);
        self.drawBall(graphics);
        self.drawAim();
        self.drawCount();
        drawFPS();
    }

    fn drawGrass(self: *const Self, graphics: *const Graphics) void {
        const columns: usize = @intFromFloat(@ceil(@as(f32, @floatFromInt(self.width)) / self.cell_width));
        const rows: usize = @intFromFloat(@ceil(@as(f32, @floatFromInt(self.height)) / self.cell_height));
        var row: usize = 0;
        while (row < rows) : (row += 1) {
            var column: usize = 0;
            while (column < columns) : (column += 1) {
                const texture = graphics.grass[(row + column) % graphics.grass.len];
                Graphics.drawTile(
                    texture,
                    @as(f32, @floatFromInt(column)) * self.cell_width,
                    @as(f32, @floatFromInt(row)) * self.cell_height,
                    self.cell_width,
                    self.cell_height,
                );
            }
        }
    }

    fn drawAim(self: *const Self) void {
        const drag = self.drag_start_pos orelse return;
        if (!rl.IsMouseButtonDown(rl.MOUSE_BUTTON_LEFT)) return;
        const mouse = rl.GetMousePosition();
        const aim = rl.Vector2{
            .x = self.golf_ball.x + (drag.x - mouse.x),
            .y = self.golf_ball.y + (drag.y - mouse.y),
        };
        rl.DrawLineV(self.golf_ball, aim, rl.RED);
    }

    fn drawGravityWells(self: *const Self, graphics: *const Graphics) void {
        const size = self.cell_width * 2.2;
        const spin = @as(f32, @floatCast(rl.GetTime())) * 40.0;
        for (self.level.gravity_wells) |well| {
            Graphics.drawCentered(graphics.gravity, well, size, size, spin);
        }
    }

    fn drawWormHoles(self: *const Self, graphics: *const Graphics) void {
        if (self.level.worm_holes) |worm_holes| {
            const size = self.cell_width * 1.45;
            const spin = @as(f32, @floatCast(rl.GetTime())) * 55.0;
            Graphics.drawCentered(graphics.wormhole, worm_holes.entry, size, size, spin);
            Graphics.drawCentered(graphics.wormhole, worm_holes.exit, size, size, -spin);
        }
    }

    fn drawWind(self: *const Self, graphics: *const Graphics) void {
        for (self.level.wind) |lane| {
            const texture = switch (lane.dir) {
                .right => graphics.wind_right,
                .left => graphics.wind_left,
                .up => graphics.wind_up,
                .down => graphics.wind_down,
            };
            Graphics.drawTile(texture, lane.tile.x, lane.tile.y, self.cell_width, self.cell_height);
        }
    }

    fn drawMovers(self: *const Self, graphics: *const Graphics) void {
        for (self.mover_pos) |mover| {
            Graphics.drawTile(graphics.mover, mover.x, mover.y, self.cell_width, self.cell_height);
        }
    }

    fn drawBumpers(self: *const Self, graphics: *const Graphics) void {
        const size = self.bumper_radius * 2.2;
        for (self.level.bumpers) |bumper| {
            Graphics.drawCentered(graphics.bumper, bumper, size, size, 0);
        }
    }

    fn drawTiles(self: *const Self, texture: rl.Texture2D, tiles: []const rl.Vector2) void {
        for (tiles) |tile| {
            Graphics.drawTile(texture, tile.x, tile.y, self.cell_width, self.cell_height);
        }
    }

    fn drawObstacles(self: *const Self, graphics: *const Graphics) void {
        for (self.level.obstacles) |obstacle| {
            Graphics.drawTile(graphics.wall, obstacle.x, obstacle.y, self.cell_width, self.cell_height);
        }
    }

    fn drawHole(self: *const Self, graphics: *const Graphics) void {
        const hole_size = self.cell_width * 1.05;
        Graphics.drawCentered(graphics.hole, self.hole_pos, hole_size, hole_size, 0);
        const flag_height = self.cell_height * 2.1;
        const flag_width = self.cell_width * 1.15;
        Graphics.drawCentered(graphics.flag, .{
            .x = self.hole_pos.x + flag_width * 0.12,
            .y = self.hole_pos.y - flag_height * 0.42,
        }, flag_width, flag_height, 0);
    }

    fn drawBall(self: *const Self, graphics: *const Graphics) void {
        const size = self.cell_width * 0.82;
        Graphics.drawCentered(graphics.ball, self.golf_ball, size, size, 0);
    }

    fn drawCount(self: *const Self) void {
        drawHudText(rl.TextFormat("Count: %d", self.count), 10, 10);
        if (self.level.sand.len > 0 or self.level.water.len > 0) {
            drawHudText("Sand and water", 10, 58);
        }
        if (self.level.gravity_wells.len > 0) {
            drawHudText("Gravity well", 10, 82);
        }
        if (self.level.bumpers.len > 0) {
            drawHudText("Bumpers", 10, 106);
        }
        if (self.level.movers.len > 0) {
            drawHudText("Moving walls", 10, 130);
        }
        if (self.level.wind.len > 0) {
            drawHudText("Wind", 10, 154);
        }
    }

    fn drawFPS() void {
        drawHudText(rl.TextFormat("Fps: %d", rl.GetFPS()), 10, 34);
    }

    fn drawHudText(text: [*:0]const u8, x: i32, y: i32) void {
        rl.DrawText(text, x + 1, y + 1, 20, rl.BLACK);
        rl.DrawText(text, x, y, 20, rl.WHITE);
    }

    pub fn deinit(self: *Self) void {
        self.gpa.free(self.mover_pos);
        self.level.deinit();
    }
};

fn velocityLength(velocity: rl.Vector2) f32 {
    return @sqrt(velocity.x * velocity.x + velocity.y * velocity.y);
}

fn circlesOverlap(pos1: rl.Vector2, radius1: f32, pos2: rl.Vector2, radius2: f32) bool {
    const dx = pos1.x - pos2.x;
    const dy = pos1.y - pos2.y;
    const radius_sum = radius1 + radius2;
    return dx * dx + dy * dy <= radius_sum * radius_sum;
}
