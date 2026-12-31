const std = @import("std");
const App = @import("app.zig").App;

pub fn main(init: std.process.Init) !void {
    var app = try App.init(init.gpa, init.io);
    defer app.deinit();
    try app.loop();
}

