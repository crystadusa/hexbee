// Hexbee is a 6502 CPU emulator
// Copyright (C) 2026  Crystadusa
// 
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
// 
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
// 
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.

const cpu_6502 = @import("cpu-6502.zig");
const raylib = @import("raylib");
const std = @import("std");

pub fn main(init: std.process.Init) void {
    // Reads rom path from the command line arguments
    var iter = init.minimal.args.iterateAllocator(init.gpa) catch |err| {
        std.debug.print("Failed with error: {}\n", .{err});
        return;
    };
    defer iter.deinit();

    _ = iter.skip();
    const rom_path = iter.next() orelse {
        _ = std.Io.File.stderr().writeStreamingAll(init.io, "Failed with error: missing rom path\n") catch {};
        return;
    };

    // Stores file rom in memory and initialize the 6502
    var cpu: cpu_6502.Cpu_6502 = undefined;
    _ = std.Io.Dir.cwd().readFile(init.io, rom_path, &cpu.ram) catch |err| {
        std.debug.print("Failed with error: {}\n", .{err});
        return;
    };

    cpu_6502.init(&cpu);

    // Window loop for raylib
    raylib.initWindow(500, 500, "Demo");
    raylib.setWindowState(raylib.ConfigFlags{ .vsync_hint = true });

    while (!raylib.windowShouldClose()) {
        // Runs one cpu instruction when n is pressed or tab is down
        if (raylib.isKeyPressed(raylib.KeyboardKey.n) or raylib.isKeyDown(raylib.KeyboardKey.tab)) cpu_6502.run(&cpu);

        // Draws register values on the window
        raylib.beginDrawing();
        raylib.clearBackground(raylib.Color.black);

        drawLabelNum("Program Counter", cpu.program_counter, 10);
        drawLabelNum("Accumulator", cpu.accumulator, 30);
        drawLabelNum("Index X", cpu.index_x, 50);
        drawLabelNum("Index Y", cpu.index_y, 70);

        const processor_status: u8 = @bitCast(cpu.processor_status);
        drawLabelNum("Processor Status", @intCast(processor_status), 90);
        drawLabelNum("Stack Pointer", cpu.stack_pointer, 110);
        drawLabelNum("Cycles", cpu.cycles, 130);

        raylib.endDrawing();
    }

    raylib.closeWindow();
}

// Draws label text and number on the window
pub fn drawLabelNum(name: []const u8, num: u32, posY: i32) void {
    var buffer: [32:0]u8 = undefined;
    _ = std.fmt.bufPrint(&buffer, "{s}: {}\x00", .{ name, num }) catch |err| {
        std.debug.print("Failed with error: {}\n", .{err});
        return;
    };

    raylib.drawText(&buffer, 50, posY, 20, raylib.Color.light_gray);
}
