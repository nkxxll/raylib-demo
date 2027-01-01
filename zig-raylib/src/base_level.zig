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
const CHOMP_CHAIN_CELLS = 5.6;
const CHOMP_PATROL_SPEED = 1.7;
const CHOMP_CHARGE_SPEED = 5.2;
const CHOMP_LEAVE_SPEED = 7.8;
const CHOMP_KNOCK_SPEED = 34.0;
const CHOMP_KNOCK_COOLDOWN = 18;
const CHOMP_DRAW_SCALE = 2.55;
const POLE_BOUNCE = 0.85;
const GATE_PHASE_SECONDS: f64 = 1.2;

const ChompMode = enum { patrol, charge, leave, gone };

const ChainChomp = struct {
    pole: rl.Vector2,
    pos: rl.Vector2,
    target: rl.Vector2,
    facing: rl.Vector2,
    mode: ChompMode,
    pole_alive: bool,
    wander_frames: u32,
    knock_cooldown: u32,
    pole_struck: bool,
    body_struck: bool,
};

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
    chomps: []ChainChomp,
    chomp_radius: f32,
    pole_radius: f32,
    chain_radius: f32,
    rng: std.Random.DefaultPrng,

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
        const chomps = try gpa.alloc(ChainChomp, level.chain_poles.len);
        errdefer gpa.free(chomps);
        const chain_radius = cell_width * CHOMP_CHAIN_CELLS;
        for (level.chain_poles, chomps) |pole, *chomp| {
            chomp.* = .{
                .pole = pole,
                .pos = .{ .x = pole.x + cell_width * 1.8, .y = pole.y },
                .target = pole,
                .facing = .{ .x = 1, .y = 0 },
                .mode = .patrol,
                .pole_alive = true,
                .wander_frames = 0,
                .knock_cooldown = 0,
                .pole_struck = false,
                .body_struck = false,
            };
        }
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
            .chomps = chomps,
            .chomp_radius = cell_width * 0.62,
            .pole_radius = cell_width * 0.30,
            .chain_radius = chain_radius,
            .rng = std.Random.DefaultPrng.init(0xC4A1_4C40),
        };
    }

    pub fn tick(self: *Self) Action {
        self.handleInput();
        self.updateMovers();
        self.updateChainChomps();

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
        self.resolveChainChomps();
        self.chargeBallIfChompOverlaps();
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
        if (gatesClosed()) v = self.gateCollision(v);
        v = self.moverCollision(v);
        v = self.bumperCollision(v);
        v = self.chainChompCollision(v);
        return v;
    }

    fn gatesClosed() bool {
        return gatesClosedAt(rl.GetTime());
    }

    fn gatesClosedAt(time: f64) bool {
        return @mod(time, GATE_PHASE_SECONDS * 2.0) < GATE_PHASE_SECONDS;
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

    fn gateCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        const Candidate = struct {
            pos: rl.Vector2,
            dist: f32,
            horizontal: bool,
            direction: f32,
        };

        var v = velocity;
        const push_eps: f32 = 0.01;
        for (self.level.gates) |gate| {
            const rect = rl.Rectangle{
                .x = gate.x,
                .y = gate.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (!rl.CheckCollisionCircleRec(self.golf_ball, self.golf_radius, rect)) continue;

            const left_x = rect.x - self.golf_radius - push_eps;
            const right_x = rect.x + rect.width + self.golf_radius + push_eps;
            const up_y = rect.y - self.golf_radius - push_eps;
            const down_y = rect.y + rect.height + self.golf_radius + push_eps;

            const candidates = [_]Candidate{
                .{
                    .pos = .{ .x = left_x, .y = self.golf_ball.y },
                    .dist = @abs(self.golf_ball.x - left_x),
                    .horizontal = true,
                    .direction = -1.0,
                },
                .{
                    .pos = .{ .x = right_x, .y = self.golf_ball.y },
                    .dist = @abs(right_x - self.golf_ball.x),
                    .horizontal = true,
                    .direction = 1.0,
                },
                .{
                    .pos = .{ .x = self.golf_ball.x, .y = up_y },
                    .dist = @abs(self.golf_ball.y - up_y),
                    .horizontal = false,
                    .direction = -1.0,
                },
                .{
                    .pos = .{ .x = self.golf_ball.x, .y = down_y },
                    .dist = @abs(down_y - self.golf_ball.y),
                    .horizontal = false,
                    .direction = 1.0,
                },
            };

            var best_clear: ?Candidate = null;
            var best_any = candidates[0];
            for (candidates) |candidate| {
                if (candidate.dist < best_any.dist) best_any = candidate;
                if (self.isPositionClearOfSolid(candidate.pos)) {
                    if (best_clear == null or candidate.dist < best_clear.?.dist) {
                        best_clear = candidate;
                    }
                }
            }

            const chosen = best_clear orelse best_any;
            self.golf_ball = chosen.pos;
            if (chosen.horizontal) {
                if (v.x * chosen.direction < 0.0) v.x = -v.x;
            } else {
                if (v.y * chosen.direction < 0.0) v.y = -v.y;
            }
        }
        return v;
    }

    fn isPositionClearOfSolid(self: *const Self, pos: rl.Vector2) bool {
        const max_x = @as(f32, @floatFromInt(self.width)) - self.golf_radius;
        const max_y = @as(f32, @floatFromInt(self.height)) - self.golf_radius;
        if (pos.x < self.golf_radius or pos.x > max_x or pos.y < self.golf_radius or pos.y > max_y) {
            return false;
        }
        const test_radius = @max(0.0, self.golf_radius - 0.05);
        for (self.level.obstacles) |obstacle| {
            const rect = rl.Rectangle{
                .x = obstacle.x,
                .y = obstacle.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (rl.CheckCollisionCircleRec(pos, test_radius, rect)) return false;
        }
        for (self.level.gates) |gate| {
            const rect = rl.Rectangle{
                .x = gate.x,
                .y = gate.y,
                .width = self.cell_width,
                .height = self.cell_height,
            };
            if (rl.CheckCollisionCircleRec(pos, test_radius, rect)) return false;
        }
        return true;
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

    fn updateChainChomps(self: *Self) void {
        const random = self.rng.random();
        for (self.chomps) |*chomp| {
            chomp.pole_struck = false;
            chomp.body_struck = false;
            if (chomp.knock_cooldown > 0) chomp.knock_cooldown -= 1;
            switch (chomp.mode) {
                .gone => {},
                .leave => {
                    self.stepLeavingChomp(chomp);
                },
                .patrol, .charge => {
                    const in_territory = distance(self.golf_ball, chomp.pole) <= self.chompTerritoryRadius();
                    if (in_territory) {
                        chomp.mode = .charge;
                        self.steerChomp(chomp, self.golf_ball, CHOMP_CHARGE_SPEED);
                    } else {
                        chomp.mode = .patrol;
                        if (chomp.wander_frames == 0 or distance(chomp.pos, chomp.target) < 4.0) {
                            chomp.target = self.randomPatrolTarget(chomp.pole, random);
                            chomp.wander_frames = 18 + random.uintLessThan(u32, 36);
                        } else {
                            chomp.wander_frames -= 1;
                        }
                        self.steerChomp(chomp, chomp.target, CHOMP_PATROL_SPEED);
                        self.keepChompOffPole(chomp);
                    }
                    self.clampChompToChain(chomp);
                },
            }
        }
    }

    fn chompHitRadius(self: *const Self) f32 {
        return self.chomp_radius * CHOMP_DRAW_SCALE / 2.0;
    }

    fn chompTerritoryRadius(self: *const Self) f32 {
        return self.chain_radius + self.chompHitRadius() + self.golf_radius;
    }

    fn poleClearance(self: *const Self) f32 {
        return self.chompHitRadius() + self.pole_radius + self.cell_width * 0.35;
    }

    fn randomPatrolTarget(self: *const Self, pole: rl.Vector2, random: std.Random) rl.Vector2 {
        const angle = random.float(f32) * std.math.tau;
        const min_reach = @min(self.poleClearance(), self.chain_radius * 0.85);
        const reach = min_reach + random.float(f32) * (self.chain_radius * 0.92 - min_reach);
        return .{
            .x = pole.x + @cos(angle) * reach,
            .y = pole.y + @sin(angle) * reach,
        };
    }

    fn keepChompOffPole(self: *const Self, chomp: *ChainChomp) void {
        if (!chomp.pole_alive) return;
        const dx = chomp.pos.x - chomp.pole.x;
        const dy = chomp.pos.y - chomp.pole.y;
        var dist = @sqrt(dx * dx + dy * dy);
        const min_dist = self.poleClearance();
        if (dist >= min_dist) return;
        var nx = dx;
        var ny = dy;
        if (dist < 0.001) {
            nx = chomp.facing.x;
            ny = chomp.facing.y;
            dist = 1;
        }
        chomp.pos.x = chomp.pole.x + nx / dist * min_dist;
        chomp.pos.y = chomp.pole.y + ny / dist * min_dist;
    }

    fn stepLeavingChomp(self: *Self, chomp: *ChainChomp) void {
        const steps: usize = 4;
        const step = CHOMP_LEAVE_SPEED / @as(f32, @floatFromInt(steps));
        var i: usize = 0;
        while (i < steps) : (i += 1) {
            chomp.pos.x += chomp.facing.x * step;
            chomp.pos.y += chomp.facing.y * step;
            if (circlesOverlap(self.golf_ball, self.golf_radius, chomp.pos, self.chompHitRadius())) {
                chomp.body_struck = true;
                chomp.knock_cooldown = 0;
                self.knockBallFromChomp(chomp);
            }
            if (self.chompOffField(chomp.pos)) {
                chomp.mode = .gone;
                return;
            }
        }
    }

    fn steerChomp(self: *Self, chomp: *ChainChomp, target: rl.Vector2, speed: f32) void {
        _ = self;
        const dx = target.x - chomp.pos.x;
        const dy = target.y - chomp.pos.y;
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist < 0.001) return;
        const step = @min(speed, dist);
        chomp.facing = .{ .x = dx / dist, .y = dy / dist };
        chomp.pos.x += chomp.facing.x * step;
        chomp.pos.y += chomp.facing.y * step;
    }

    fn clampChompToChain(self: *const Self, chomp: *ChainChomp) void {
        const dx = chomp.pos.x - chomp.pole.x;
        const dy = chomp.pos.y - chomp.pole.y;
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist <= self.chain_radius or dist < 0.001) return;
        chomp.pos.x = chomp.pole.x + dx / dist * self.chain_radius;
        chomp.pos.y = chomp.pole.y + dy / dist * self.chain_radius;
    }

    fn chompOffField(self: *const Self, pos: rl.Vector2) bool {
        const margin = self.chomp_radius;
        return pos.x < -margin or pos.y < -margin or
            pos.x > @as(f32, @floatFromInt(self.width)) + margin or
            pos.y > @as(f32, @floatFromInt(self.height)) + margin;
    }

    fn chainChompCollision(self: *Self, velocity: rl.Vector2) rl.Vector2 {
        var v = velocity;
        for (self.chomps) |*chomp| {
            if (chomp.pole_alive and circlesOverlap(self.golf_ball, self.golf_radius, chomp.pole, self.pole_radius)) {
                chomp.pole_struck = true;
                v = bounceOffCircle(self, chomp.pole, self.pole_radius, v, POLE_BOUNCE);
            }
            if (chomp.mode != .gone and circlesOverlap(self.golf_ball, self.golf_radius, chomp.pos, self.chompHitRadius())) {
                chomp.body_struck = true;
                separateFromCircle(self, chomp.pos, self.chompHitRadius());
            }
        }
        return v;
    }

    fn resolveChainChomps(self: *Self) void {
        for (self.chomps) |*chomp| {
            if (chomp.pole_struck and chomp.pole_alive) {
                chomp.pole_alive = false;
                chomp.knock_cooldown = 0;
                if (chomp.mode != .gone) chomp.mode = .leave;
            }
            if (chomp.body_struck and chomp.mode != .gone and (chomp.mode == .leave or chomp.knock_cooldown == 0)) {
                self.knockBallFromChomp(chomp);
            }
        }
    }

    fn chargeBallIfChompOverlaps(self: *Self) void {
        for (self.chomps) |*chomp| {
            if (chomp.mode == .gone) continue;
            if (!circlesOverlap(self.golf_ball, self.golf_radius, chomp.pos, self.chompHitRadius())) continue;
            if (chomp.mode == .leave or chomp.knock_cooldown == 0) {
                self.knockBallFromChomp(chomp);
            } else {
                separateFromCircle(self, chomp.pos, self.chompHitRadius());
            }
        }
    }

    fn knockBallFromChomp(self: *Self, chomp: *ChainChomp) void {
        var dir = chomp.facing;
        if (velocityLength(dir) < 0.001) dir = .{ .x = 1, .y = 0 };
        separateFromCircle(self, chomp.pos, self.chompHitRadius());
        self.golf_ball_velocity = .{
            .x = dir.x * CHOMP_KNOCK_SPEED,
            .y = dir.y * CHOMP_KNOCK_SPEED,
        };
        self.rolling = true;
        chomp.knock_cooldown = CHOMP_KNOCK_COOLDOWN;
    }

    pub fn draw(self: *const Self, graphics: *const Graphics) void {
        rl.ClearBackground(rl.GREEN);
        self.drawGrass(graphics);
        self.drawWind(graphics);
        self.drawTiles(graphics.sand, self.level.sand);
        self.drawTiles(graphics.water, self.level.water);
        self.drawGates(graphics);
        self.drawObstacles(graphics);
        self.drawMovers(graphics);
        self.drawChainChomps(graphics);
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

    fn drawChainChomps(self: *const Self, graphics: *const Graphics) void {
        const pole_size = self.cell_width * 1.45;
        const chomp_size = self.chomp_radius * CHOMP_DRAW_SCALE;
        for (self.chomps) |chomp| {
            if (chomp.pole_alive) {
                self.drawChain(chomp.pole, chomp.pos);
                Graphics.drawCentered(graphics.pole, chomp.pole, pole_size, pole_size, 0);
            }
            if (chomp.mode == .gone) continue;
            // The sprite art faces left, while atan2 is 0 when facing right.
            const rotation = std.math.atan2(chomp.facing.y, chomp.facing.x) * (180.0 / std.math.pi) + 180.0;
            Graphics.drawCentered(graphics.chain_chomp, chomp.pos, chomp_size, chomp_size, rotation);
        }
    }

    fn drawChain(self: *const Self, pole: rl.Vector2, chomp: rl.Vector2) void {
        const dx = chomp.x - pole.x;
        const dy = chomp.y - pole.y;
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist < 1.0) return;
        rl.DrawLineV(pole, chomp, rl.BLACK);
        const spacing = self.cell_width * 0.38;
        const links = @max(@as(usize, 2), @as(usize, @intFromFloat(dist / spacing)));
        const outer = self.cell_width * 0.22;
        const inner = self.cell_width * 0.12;
        var i: usize = 1;
        while (i < links) : (i += 1) {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(links));
            const link = rl.Vector2{
                .x = pole.x + dx * t,
                .y = pole.y + dy * t,
            };
            rl.DrawCircleV(link, outer, rl.BLACK);
            rl.DrawCircleV(link, inner, rl.GRAY);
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

    fn drawGates(self: *const Self, graphics: *const Graphics) void {
        const texture = if (gatesClosed()) graphics.gate_closed else graphics.gate_open;
        self.drawTiles(texture, self.level.gates);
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
        if (self.level.chain_poles.len > 0) {
            drawHudText("Chain chomp", 10, 178);
        }
        if (self.level.gates.len > 0) {
            drawHudText("Timed gates", 10, 250);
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
        self.gpa.free(self.chomps);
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

fn distance(a: rl.Vector2, b: rl.Vector2) f32 {
    const dx = a.x - b.x;
    const dy = a.y - b.y;
    return @sqrt(dx * dx + dy * dy);
}

fn separateFromCircle(self: *BaseLevel, center: rl.Vector2, radius: f32) void {
    var dx = self.golf_ball.x - center.x;
    var dy = self.golf_ball.y - center.y;
    var dist = @sqrt(dx * dx + dy * dy);
    if (dist < 0.001) {
        dx = 1;
        dy = 0;
        dist = 1;
    }
    const min_dist = self.golf_radius + radius;
    self.golf_ball.x = center.x + dx / dist * min_dist;
    self.golf_ball.y = center.y + dy / dist * min_dist;
}

fn bounceOffCircle(self: *BaseLevel, center: rl.Vector2, radius: f32, velocity: rl.Vector2, restitution: f32) rl.Vector2 {
    var dx = self.golf_ball.x - center.x;
    var dy = self.golf_ball.y - center.y;
    var dist = @sqrt(dx * dx + dy * dy);
    if (dist < 0.001) {
        dx = 1;
        dy = 0;
        dist = 1;
    }
    const nx = dx / dist;
    const ny = dy / dist;
    separateFromCircle(self, center, radius);
    var v = velocity;
    const closing = v.x * nx + v.y * ny;
    if (closing < 0) {
        v.x -= (1.0 + restitution) * closing * nx;
        v.y -= (1.0 + restitution) * closing * ny;
    }
    return v;
}

fn initTestLevel(gpa: std.mem.Allocator) !BaseLevel {
    const source = blk: {
        for (levels.catalog) |entry| {
            if (std.mem.eql(u8, entry.name, "Level 12")) break :blk entry.source;
        }
        break :blk levels.catalog[levels.catalog.len - 1].source;
    };
    const width: i32 = 1600;
    const height: i32 = 900;
    const cell_width = LevelParser.cellWidth(width);
    const level = try LevelParser.parseText(gpa, width, height, source);
    const radius = cell_width / 2 - 4;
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
        .mover_pos = try gpa.alloc(rl.Vector2, 0),
        .bumper_radius = cell_width * 0.55,
        .rolling = false,
        .shot_origin = level.ball,
        .chomps = try gpa.alloc(ChainChomp, 0),
        .chomp_radius = cell_width * 0.62,
        .pole_radius = cell_width * 0.30,
        .chain_radius = cell_width * CHOMP_CHAIN_CELLS,
        .rng = std.Random.DefaultPrng.init(0xC4A1_4C40),
    };
}

test "gates alternate closed and open every 1.2 seconds" {
    try std.testing.expect(BaseLevel.gatesClosedAt(0.0));
    try std.testing.expect(BaseLevel.gatesClosedAt(0.6));
    try std.testing.expect(BaseLevel.gatesClosedAt(1.199));
    try std.testing.expect(!BaseLevel.gatesClosedAt(1.2));
    try std.testing.expect(!BaseLevel.gatesClosedAt(2.0));
    try std.testing.expect(!BaseLevel.gatesClosedAt(2.399));
    try std.testing.expect(BaseLevel.gatesClosedAt(2.4));
    try std.testing.expect(!BaseLevel.gatesClosedAt(3.6));
}

test "closed gate reflects approaching ball" {
    const gpa = std.testing.allocator;
    var base = try initTestLevel(gpa);
    defer base.deinit();

    const mid_gate = base.level.gates[base.level.gates.len / 2];
    base.golf_ball = .{
        .x = mid_gate.x - base.golf_radius + 3.0,
        .y = mid_gate.y + base.cell_height / 2.0,
    };
    const reflected = base.gateCollision(.{ .x = 8.0, .y = 1.5 });
    try std.testing.expect(reflected.x < 0.0);
    try std.testing.expectApproxEqAbs(@as(f32, -8.0), reflected.x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), reflected.y, 0.001);
    try std.testing.expect(!base.overlapsTiles(base.level.gates));
}

test "closing gate pushes resting ball out cleanly without oscillation" {
    const gpa = std.testing.allocator;
    var base = try initTestLevel(gpa);
    defer base.deinit();

    const mid_gate = base.level.gates[base.level.gates.len / 2];
    // Place ball resting near the vertical seam between two adjacent gate tiles.
    base.golf_ball = .{
        .x = mid_gate.x + base.cell_width / 2.0 - 1.0,
        .y = mid_gate.y + base.cell_height - 1.0,
    };

    var v = base.gateCollision(.{ .x = 0, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), v.x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), v.y, 0.001);
    try std.testing.expect(!base.overlapsTiles(base.level.gates));
    try std.testing.expect(!base.overlapsTiles(base.level.obstacles));

    const settled = base.golf_ball;
    for (0..30) |_| {
        v = base.gateCollision(v);
        try std.testing.expectApproxEqAbs(settled.x, base.golf_ball.x, 0.001);
        try std.testing.expectApproxEqAbs(settled.y, base.golf_ball.y, 0.001);
    }
}
