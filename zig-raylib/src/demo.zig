const std = @import("std");
const Action = @import("app_state.zig").Action;
const rl = @import("raylib.zig");

const circle_color = rl.BLUE;
const planet_color = rl.RED;
const radius: f32 = 20.0;
const planet_radius: f32 = 5.0;

const Planet = struct {
    pos: rl.Vector2,
    gravity_const: f32,
    range: f32,
};

pub const Demo = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    circles: std.ArrayList(rl.Vector2),
    velocities: std.ArrayList(rl.Vector2),
    planets: std.ArrayList(Planet),

    const Self = @This();

    pub fn init(gpa: std.mem.Allocator, io: std.Io, width: i32, height: i32) !Self {
        var planets = try std.ArrayList(Planet).initCapacity(gpa, 5);
        errdefer planets.deinit(gpa);
        try addRandomPlanets(gpa, &planets, (std.Random.IoSource{ .io = io }).interface(), width, height);
        return .{
            .gpa = gpa,
            .io = io,
            .circles = try std.ArrayList(rl.Vector2).initCapacity(gpa, 16),
            .velocities = try std.ArrayList(rl.Vector2).initCapacity(gpa, 16),
            .planets = planets,
        };
    }

    pub fn tick(self: *Self) !Action {
        try onClick(self.gpa, &self.circles, &self.velocities, &(std.Random.IoSource{ .io = self.io }).interface());
        friction(self.velocities.items);
        applyGravity(self.circles.items, self.velocities.items, self.planets.items);
        detectCollision(self.circles.items, self.velocities.items);
        applyVelocity(self.circles.items, self.velocities.items);
        return .stay;
    }

    pub fn draw(self: Self) void {
        rl.ClearBackground(rl.RAYWHITE);
        drawCircles(self.circles.items);
        drawPlanets(self.planets.items);
        drawConnected(self.circles.items);
    }

    pub fn deinit(self: *Self) void {
        self.circles.deinit(self.gpa);
        self.velocities.deinit(self.gpa);
        self.planets.deinit(self.gpa);
    }
};

fn onClick(
    allocator: std.mem.Allocator,
    circles: *std.ArrayList(rl.Vector2),
    velocities: *std.ArrayList(rl.Vector2),
    random: *const std.Random,
) !void {
    if (!rl.IsMouseButtonPressed(rl.MOUSE_BUTTON_LEFT)) return;
    const mouse_pos = rl.GetMousePosition();
    try circles.append(allocator, mouse_pos);
    try velocities.append(allocator, .{
        .x = @as(f32, @floatFromInt(random.uintLessThan(u32, 100))) / 100.0,
        .y = @as(f32, @floatFromInt(random.uintLessThan(u32, 100))) / 100.0,
    });
}

fn drawCircles(circles: []const rl.Vector2) void {
    for (circles) |circle| {
        rl.DrawCircleV(circle, radius, circle_color);
    }
}

fn drawPlanets(planets: []const Planet) void {
    for (planets) |planet| {
        rl.DrawCircleV(planet.pos, planet_radius, planet_color);
    }
}

fn inRange(a: rl.Vector2, b: rl.Vector2, rad_a: f32, rad_b: f32) bool {
    const dist_x = a.x - b.x;
    const dist_y = a.y - b.y;
    const range_sum = rad_a + rad_b;
    return range_sum * range_sum > dist_x * dist_x + dist_y * dist_y;
}

fn applyGravity(circles: []const rl.Vector2, velocities: []rl.Vector2, planets: []const Planet) void {
    for (circles, 0..) |circle, i| {
        var velocity = &velocities[i];
        for (planets) |planet| {
            if (!inRange(circle, planet.pos, radius, planet.range)) continue;
            const dx = planet.pos.x - circle.x;
            const dy = planet.pos.y - circle.y;
            const strength = @abs(planet.range - @sqrt(dx * dx + dy * dy));
            velocity.x += strength * planet.gravity_const / 1000.0 * dx;
            velocity.y += strength * planet.gravity_const / 1000.0 * dy;
        }
    }
}

fn detectCollision(circles: []rl.Vector2, velocities: []rl.Vector2) void {
    const current_width = rl.GetScreenWidth();
    const current_height = rl.GetScreenHeight();
    var i: usize = 0;
    while (i < circles.len) : (i += 1) {
        const circle = &circles[i];
        const velocity = &velocities[i];

        var j: usize = i + 1;
        while (j < circles.len) : (j += 1) {
            const other_circle = &circles[j];
            const other_velocity = &velocities[j];

            const dx = other_circle.x - circle.x;
            const dy = other_circle.y - circle.y;
            const d = dx * dx + dy * dy;
            const min_dist = radius * 2.0;

            if (d < min_dist * min_dist) {
                const length = @sqrt(d);
                const normal = if (length > 0.0)
                    rl.Vector2{ .x = dx / length, .y = dy / length }
                else
                    rl.Vector2{ .x = 1.0, .y = 0.0 };

                const rv = rl.Vector2{
                    .x = other_velocity.x - velocity.x,
                    .y = other_velocity.y - velocity.y,
                };
                const vel_along_normal = rv.x * normal.x + rv.y * normal.y;
                if (vel_along_normal > 0.0) continue;

                const restitution: f32 = 1.0;
                const impulse_magnitude = -(1.0 + restitution) * vel_along_normal / 2.0;
                velocity.x -= impulse_magnitude * normal.x;
                velocity.y -= impulse_magnitude * normal.y;
                other_velocity.x += impulse_magnitude * normal.x;
                other_velocity.y += impulse_magnitude * normal.y;
            }
        }

        const max_x = @as(f32, @floatFromInt(current_width)) - radius;
        const max_y = @as(f32, @floatFromInt(current_height)) - radius;
        if (circle.x >= max_x) {
            circle.x = max_x;
            if (velocity.x > 0.0) velocity.x = -velocity.x;
        }
        if (circle.x <= radius) {
            circle.x = radius;
            if (velocity.x < 0.0) velocity.x = -velocity.x;
        }
        if (circle.y >= max_y) {
            circle.y = max_y;
            if (velocity.y > 0.0) velocity.y = -velocity.y;
        }
        if (circle.y <= radius) {
            circle.y = radius;
            if (velocity.y < 0.0) velocity.y = -velocity.y;
        }
    }
}

fn addRandomPlanets(
    allocator: std.mem.Allocator,
    planets: *std.ArrayList(Planet),
    random: std.Random,
    width: i32,
    height: i32,
) !void {
    const count = 3 + random.uintLessThan(u32, 5);
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        try planets.append(allocator, .{
            .pos = .{
                .x = @floatFromInt(random.uintLessThan(u32, @intCast(@max(1, width - 90)))),
                .y = @floatFromInt(random.uintLessThan(u32, @intCast(@max(1, height - 90)))),
            },
            .gravity_const = @as(f32, @floatFromInt(random.uintLessThan(u32, 90))) / 100.0,
            .range = 50.0 + @as(f32, @floatFromInt(random.uintLessThan(u32, 100))),
        });
    }
}

fn friction(velocities: []rl.Vector2) void {
    for (velocities) |*velocity| {
        velocity.x *= 0.999;
        velocity.y *= 0.999;
    }
}

fn applyVelocity(circles: []rl.Vector2, velocities: []const rl.Vector2) void {
    for (circles, velocities) |*circle, velocity| {
        circle.x += velocity.x;
        circle.y += velocity.y;
    }
}

fn drawConnected(circles: []const rl.Vector2) void {
    var i: usize = 0;
    while (i < circles.len) : (i += 1) {
        var j: usize = i;
        while (j < circles.len) : (j += 1) {
            rl.DrawLineV(circles[i], circles[j], rl.BLUE);
        }
    }
}
