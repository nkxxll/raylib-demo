const rl = @import("raylib.zig");

const grass_a_png = @embedFile("../assets/grass_a.png");
const grass_b_png = @embedFile("../assets/grass_b.png");
const wall_png = @embedFile("../assets/wall.png");
const ball_png = @embedFile("../assets/ball.png");
const hole_png = @embedFile("../assets/hole.png");
const flag_png = @embedFile("../assets/flag.png");
const wormhole_png = @embedFile("../assets/wormhole.png");
const wind_right_png = @embedFile("../assets/wind_right.png");
const wind_left_png = @embedFile("../assets/wind_left.png");
const wind_up_png = @embedFile("../assets/wind_up.png");
const wind_down_png = @embedFile("../assets/wind_down.png");
const mover_png = @embedFile("../assets/mover.png");
const bumper_png = @embedFile("../assets/bumper.png");
const gravity_png = @embedFile("../assets/gravity.png");
const sand_png = @embedFile("../assets/sand.png");
const water_png = @embedFile("../assets/water.png");
const chain_chomp_png = @embedFile("../assets/chain_chomp.png");
const pole_png = @embedFile("../assets/pole.png");
const gate_closed_png = @embedFile("../assets/gate_closed.png");
const gate_open_png = @embedFile("../assets/gate_open.png");

pub const Graphics = struct {
    grass: [2]rl.Texture2D,
    wall: rl.Texture2D,
    ball: rl.Texture2D,
    hole: rl.Texture2D,
    flag: rl.Texture2D,
    wormhole: rl.Texture2D,
    wind_right: rl.Texture2D,
    wind_left: rl.Texture2D,
    wind_up: rl.Texture2D,
    wind_down: rl.Texture2D,
    mover: rl.Texture2D,
    bumper: rl.Texture2D,
    gravity: rl.Texture2D,
    sand: rl.Texture2D,
    water: rl.Texture2D,
    chain_chomp: rl.Texture2D,
    pole: rl.Texture2D,
    gate_closed: rl.Texture2D,
    gate_open: rl.Texture2D,

    const Self = @This();

    pub fn init() !Self {
        return .{
            .grass = .{ try loadTexture(grass_a_png), try loadTexture(grass_b_png) },
            .wall = try loadTexture(wall_png),
            .ball = try loadTexture(ball_png),
            .hole = try loadTexture(hole_png),
            .flag = try loadTexture(flag_png),
            .wormhole = try loadTexture(wormhole_png),
            .wind_right = try loadTexture(wind_right_png),
            .wind_left = try loadTexture(wind_left_png),
            .wind_up = try loadTexture(wind_up_png),
            .wind_down = try loadTexture(wind_down_png),
            .mover = try loadTexture(mover_png),
            .bumper = try loadTexture(bumper_png),
            .gravity = try loadTexture(gravity_png),
            .sand = try loadTexture(sand_png),
            .water = try loadTexture(water_png),
            .chain_chomp = try loadTexture(chain_chomp_png),
            .pole = try loadTexture(pole_png),
            .gate_closed = try loadTexture(gate_closed_png),
            .gate_open = try loadTexture(gate_open_png),
        };
    }

    pub fn deinit(self: *Self) void {
        for (self.grass) |texture| rl.UnloadTexture(texture);
        rl.UnloadTexture(self.wall);
        rl.UnloadTexture(self.ball);
        rl.UnloadTexture(self.hole);
        rl.UnloadTexture(self.flag);
        rl.UnloadTexture(self.wormhole);
        rl.UnloadTexture(self.wind_right);
        rl.UnloadTexture(self.wind_left);
        rl.UnloadTexture(self.wind_up);
        rl.UnloadTexture(self.wind_down);
        rl.UnloadTexture(self.mover);
        rl.UnloadTexture(self.bumper);
        rl.UnloadTexture(self.gravity);
        rl.UnloadTexture(self.sand);
        rl.UnloadTexture(self.water);
        rl.UnloadTexture(self.chain_chomp);
        rl.UnloadTexture(self.pole);
        rl.UnloadTexture(self.gate_closed);
        rl.UnloadTexture(self.gate_open);
        self.* = undefined;
    }

    pub fn drawTile(texture: rl.Texture2D, x: f32, y: f32, width: f32, height: f32) void {
        drawSprite(texture, .{
            .x = x,
            .y = y,
            .width = width,
            .height = height,
        }, .{ .x = 0, .y = 0 }, 0);
    }

    pub fn drawCentered(texture: rl.Texture2D, center: rl.Vector2, width: f32, height: f32, rotation: f32) void {
        drawSprite(texture, .{
            .x = center.x,
            .y = center.y,
            .width = width,
            .height = height,
        }, .{ .x = width / 2, .y = height / 2 }, rotation);
    }
};

fn loadTexture(bytes: []const u8) !rl.Texture2D {
    const image = rl.LoadImageFromMemory(".png", bytes.ptr, @intCast(bytes.len));
    if (image.data == null) return error.TextureLoadFailed;
    defer rl.UnloadImage(image);

    const texture = rl.LoadTextureFromImage(image);
    if (texture.id == 0) return error.TextureLoadFailed;
    rl.SetTextureFilter(texture, rl.TEXTURE_FILTER_POINT);
    return texture;
}

fn drawSprite(texture: rl.Texture2D, dest: rl.Rectangle, origin: rl.Vector2, rotation: f32) void {
    const source = rl.Rectangle{
        .x = 0,
        .y = 0,
        .width = @floatFromInt(texture.width),
        .height = @floatFromInt(texture.height),
    };
    rl.DrawTexturePro(texture, source, dest, origin, rotation, rl.WHITE);
}
