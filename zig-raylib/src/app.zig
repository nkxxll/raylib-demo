const std = @import("std");
const Screen = @import("app_state.zig").Screen;
const Action = @import("app_state.zig").Action;
const Choose = @import("choose.zig").Choose;
const Demo = @import("demo.zig").Demo;
const BaseLevel = @import("base_level.zig").BaseLevel;
const Graphics = @import("graphics.zig").Graphics;
const levels = @import("levels.zig");
const rl = @import("raylib.zig");

const WIDTH: i32 = 1600;
const HEIGHT: i32 = 900;

pub const App = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    screen: Screen,
    choose: Choose,
    demo: Demo,
    level: ?BaseLevel,
    graphics: ?Graphics,

    const Self = @This();

    pub fn init(gpa: std.mem.Allocator, io: std.Io) !Self {
        return .{
            .gpa = gpa,
            .io = io,
            .screen = .choose,
            .choose = .{},
            .demo = try Demo.init(gpa, io, WIDTH, HEIGHT),
            .level = null,
            .graphics = null,
        };
    }

    pub fn tick(self: *Self) !void {
        const action: Action = switch (self.screen) {
            .choose => self.choose.tick(),
            .demo => try self.demo.tick(),
            .level => if (self.level) |*level| level.tick() else .menu,
        };
        try self.apply(action);
    }

    fn apply(self: *Self, action: Action) !void {
        switch (action) {
            .stay => {},
            .menu => {
                self.unloadLevel();
                self.screen = .choose;
            },
            .demo => {
                self.unloadLevel();
                self.screen = .demo;
            },
            .level => |index| {
                if (index >= levels.catalog.len) return;
                self.unloadLevel();
                self.level = try BaseLevel.init(self.gpa, self.io, WIDTH, HEIGHT, levels.catalog[index]);
                self.screen = .{ .level = index };
            },
        }
    }

    fn unloadLevel(self: *Self) void {
        if (self.level) |*level| {
            level.deinit();
            self.level = null;
        }
    }

    pub fn draw(self: *Self) void {
        switch (self.screen) {
            .choose => Choose.draw(),
            .demo => self.demo.draw(),
            .level => if (self.level) |level| {
                if (self.graphics) |*graphics| level.draw(graphics);
            },
        }
    }

    pub fn loop(self: *Self) !void {
        rl.InitWindow(WIDTH, HEIGHT, "Application");
        defer rl.CloseWindow();
        rl.SetTargetFPS(60);

        self.graphics = try Graphics.init();
        defer {
            if (self.graphics) |*graphics| graphics.deinit();
            self.graphics = null;
        }

        while (!rl.WindowShouldClose()) {
            try self.tick();
            rl.BeginDrawing();
            self.draw();
            rl.EndDrawing();
        }
    }

    pub fn deinit(self: *Self) void {
        self.unloadLevel();
        self.demo.deinit();
    }
};
