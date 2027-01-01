pub const main = @import("src/main.zig").main;

test {
    _ = @import("src/level_parser.zig");
    _ = @import("src/levels.zig");
    _ = @import("src/base_level.zig");
}
