const Action = @import("app_state.zig").Action;
const levels = @import("levels.zig");
const rl = @import("raylib.zig");

pub const Choose = struct {
    const Self = @This();
    const menu_count = 1 + levels.catalog.len;
    const colors = [_]rl.Color{ rl.RED, rl.BLUE, rl.GREEN, rl.MAGENTA, rl.PURPLE };

    pub fn tick(_: *Self) Action {
        if (!rl.IsMouseButtonPressed(rl.MOUSE_BUTTON_LEFT)) return .stay;

        const current_height = rl.GetScreenHeight();
        const mouse_y = rl.GetMouseY();
        const index = segmentIndex(mouse_y, current_height) orelse return .stay;
        if (index == 0) return .demo;
        return .{ .level = index - 1 };
    }

    pub fn draw() void {
        const current_width = rl.GetScreenWidth();
        const current_height = rl.GetScreenHeight();

        var i: usize = 0;
        while (i < menu_count) : (i += 1) {
            const top = segmentTop(i, current_height);
            const bottom = segmentTop(i + 1, current_height);
            rl.DrawRectangleV(
                .{ .x = 0, .y = @floatFromInt(top) },
                .{ .x = @floatFromInt(current_width), .y = @floatFromInt(bottom - top) },
                colors[i % colors.len],
            );
            rl.DrawText(itemName(i), 10, top + 8, 20, rl.WHITE);
        }
    }

    fn itemName(index: usize) [*:0]const u8 {
        if (index == 0) return "Demo";
        return levels.catalog[index - 1].name.ptr;
    }

    fn segmentTop(index: usize, height: i32) i32 {
        return @intCast(@divTrunc(@as(i64, height) * @as(i64, @intCast(index)), menu_count));
    }

    fn segmentIndex(mouse_y: i32, height: i32) ?usize {
        if (mouse_y < 0 or mouse_y >= height) return null;
        var i: usize = 0;
        while (i < menu_count) : (i += 1) {
            if (mouse_y >= segmentTop(i, height) and mouse_y < segmentTop(i + 1, height)) return i;
        }
        return menu_count - 1;
    }
};
