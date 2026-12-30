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

const std = @import("std");

const MAX_MEMORY_ADDRESS = 0x2000;

const ProcessorStatus = packed struct(u8) { carry: u1, zero: u1, interrupt_disable: u1, decimal_mode: u1, break_command: u1, ONE: u1, overflow: u1, negative: u1 };

pub const Cpu_6502 = struct {
    accumulator: u8,
    index_x: u8,
    index_y: u8,
    processor_status: ProcessorStatus,

    stack_pointer: u8,
    program_counter: u16,

    cycles: u32,

    ram: [MAX_MEMORY_ADDRESS]u8,
};

// Runs reset routine on the 6502 processor
pub fn init(cpu: *Cpu_6502) void {
    // The interrupt disable flag is set on reset
    cpu.processor_status.interrupt_disable = 1;

    // The break and unused flags are set when read from the stack
    cpu.processor_status.break_command = 1;
    cpu.processor_status.ONE = 1;

    // (DEBUG) this is to test a specific function
    cpu.processor_status.decimal_mode = 0;
    cpu.accumulator = 14;
    cpu.index_x = 2;
    cpu.index_y = 226;
    cpu.stack_pointer = 0xFF;

    cpu.program_counter = 0;
    cpu.cycles = 0;

    // The reset vector at address 0xFFFC contains the initial program counter
    // cpu.program_counter = std.mem.readInt(u16, cpu.ram[0x1FFC..0x1FFE], std.lang.Endian.little);
}

// Reads and writes bytes from memory
fn readU8(mem: []u8, index: usize) u8 {
    return mem[index % mem.len];
}

fn writeU8(mem: []u8, index: usize, value: u8) void {
    mem[index % mem.len] = value;
}

fn readU16(mem: []u8, index: usize) u16 {
    return readU8(mem, index) | (@as(u16, readU8(mem, index +% 1)) << 8);
}

fn writeU16(mem: []u8, index: usize, value: u16) void {
    writeU8(mem, index, @truncate(value));
    writeU8(mem, index +% 1, @truncate(value >> 8));
}

// Reads the absolute address from the two bytes after the program counter
fn readAbs(cpu: *Cpu_6502) u16 {
    return readU16(&cpu.ram, cpu.program_counter +% 1);
}

// Add accumulator with carry opcode implementation
// sets the carry, zero, overflow, and negative flags
// decimal mode sets the zero flag like binary mode
// decimal mode adds the lower and upper nibbles independently
// decimal mode adds 6 to the lower nibble and 1 to the upper nibble when low >= 10
// decimal mode sets the overflow and negative flags before checking the upper nibble
// decimal mode adds 6 to the upper nibble when high >= 10
fn addWithCarry(cpu: *Cpu_6502, value: u8) void {
    if (cpu.processor_status.decimal_mode == 0) {
        var uresult, const carry0 = @addWithOverflow(cpu.accumulator, cpu.processor_status.carry);
        var iresult, const overflow0 = @addWithOverflow(@as(i8, @bitCast(cpu.accumulator)), cpu.processor_status.carry);
        uresult, const carry1 = @addWithOverflow(uresult, value);
        iresult, const overflow1 = @addWithOverflow(iresult, @as(i8, @bitCast(value)));

        cpu.processor_status.carry = carry0 | carry1;
        cpu.processor_status.overflow = overflow0 | overflow1;
        cpu.processor_status.zero = if (uresult == 0) 1 else 0;
        cpu.processor_status.negative = if (uresult & 0x80 != 0) 1 else 0;

        cpu.accumulator = uresult;
    } else {
        var low = (cpu.accumulator & 0x0F) + (value & 0x0F) + cpu.processor_status.carry;
        const high, var carry0 = @addWithOverflow(cpu.accumulator & 0xF0, value & 0xF0);
        _, const overflow0 = @addWithOverflow(@as(i8, @bitCast(cpu.accumulator & 0xF0)), @as(i8, @bitCast(value & 0xF0)));

        cpu.processor_status.zero = if (low +% high == 0) 1 else 0;

        if (low > 9) low = ((low +% 6) & 0xF) +% 0x10;
        var result, const carry1 = @addWithOverflow(low, high);
        _, const overflow1 = @addWithOverflow(@as(i8, @bitCast(low)), @as(i8, @bitCast(high)));

        cpu.processor_status.overflow = overflow0 | overflow1;
        cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

        if (result >= 0xA0) {
            result +%= 60;
            carry0 = 1;
        }

        cpu.processor_status.carry = carry0 | carry1;
        cpu.accumulator = result;
    }
}

// Subtract accumulator with carry opcode implementation
// sets the carry, zero, overflow, and negative flags
// decimal mode sets all flags like binary mode
// decimal mode subtracts the lower and upper nibbles independently
// decimal mode subtracts 6 from the lower nibble and 1 from the upper nibble when low < 0
// decimal mode subtracts 6 from the upper nibble when high < 0
fn subtractWithCarry(cpu: *Cpu_6502, value: u8) void {
    var uresult, var carry0 = @subWithOverflow(cpu.accumulator, ~cpu.processor_status.carry);
    var iresult, const overflow0 = @subWithOverflow(@as(i8, @bitCast(cpu.accumulator)), ~cpu.processor_status.carry);
    uresult, var carry1 = @subWithOverflow(uresult, value);
    iresult, const overflow1 = @subWithOverflow(iresult, @as(i8, @bitCast(value)));

    cpu.processor_status.carry = ~(carry0 | carry1);
    cpu.processor_status.overflow = overflow0 | overflow1;
    cpu.processor_status.zero = if (uresult == 0) 1 else 0;
    cpu.processor_status.negative = if (iresult < 0) 1 else 0;

    if (cpu.processor_status.decimal_mode == 0) {
        cpu.accumulator = uresult;
    } else {
        const high, carry0 = @subWithOverflow(cpu.accumulator & 0xF0, value & 0xF0);

        var low = (cpu.accumulator & 0x0F) -% (value & 0x0F) -% ~cpu.processor_status.carry;
        if (low & 0x80 != 0) low = ((low -% 6) & 0xF) -% 0x10;

        var result, carry1 = @addWithOverflow(high, low);
        if (carry0 | ~carry1 != 0) result -%= 0x60;
        cpu.accumulator = result;
    }
}

// Branch opcode implementation
// add an extra cycle for branching
// add another cycle if program counter low overflows when adding rel
inline fn branch(cpu: *Cpu_6502, isZeroCond: u1) void {
    if (isZeroCond == 0) {
        const relative = readU8(&cpu.ram, cpu.program_counter +% 1);
        const program_counter = cpu.program_counter +% 2;
        cpu.program_counter = @bitCast(@as(i16, @bitCast(program_counter)) +% @as(i8, @bitCast(relative)));

        _, const carry = @addWithOverflow(@as(u8, @truncate(program_counter)), relative);
        cpu.cycles += if (carry == 0) 3 else 4;
    } else {
        cpu.program_counter +%= 2;
        cpu.cycles += 2;
    }
}

// Currently runs one 6802 instruction
pub fn run(cpu: *Cpu_6502) void {
    switch (readU8(&cpu.ram, cpu.program_counter)) {
        // Break with implied addressing mode
        // BRK : jumps to non maskable interrupt handler at address 0xFFFE
        // stores (program counter + 2) at page 1 and before the stack pointer
        // stores processor status with the break command bit set in page 1 and before the return address
        // stack pointer = stack pointer - 3
        // sets the interrupt disable bit
        0x00 => {
            cpu.stack_pointer -%= 3;
            writeU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer +% 1), @backingInt(cpu.processor_status));
            writeU16(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer +% 2), cpu.program_counter +% 2);

            cpu.processor_status.interrupt_disable = 1;
            cpu.program_counter = readU16(&cpu.ram, 0xFFFE);
            cpu.cycles +%= 7;
        },

        // OR accumulator with indexed indirect addressing mode
        // opcode ORA ($zp,x) : register a = register a | value in (address at page 0 and address (zp + register x))
        // sets the zero and negative flags
        0x01 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator |= readU8(&cpu.ram, zero_page_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // OR accumulator with zero page addressing mode
        // opcode ORA $zp : register a = register a | value in address zp
        // sets the zero and negative flags
        0x05 => {
            cpu.accumulator |= readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Arithmetic shift left with zero page addressing mode
        // opcode ASL $zp : stores (value in address zp << 1) in address zp
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0x06 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address);

            const result = zero_page << 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Push processor status on stack with implied addressing mode
        // opcode PHP : stores processor status with the break command bit set in page 1 and the stack pointer
        // stack pointer = stack pointer - 1
        0x08 => {
            writeU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer), @backingInt(cpu.processor_status));
            cpu.stack_pointer -%= 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 3;
        },

        // OR accumulator with immediate addressing mode
        // opcode ORA #imm : register a = register a | imm
        // sets the zero and negative flags
        0x09 => {
            cpu.accumulator |= readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Arithmetic shift left with accumulator addressing mode
        // opcode ASL A : register a = register a << 1
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        0x0A => {
            cpu.processor_status.carry = @truncate(cpu.accumulator >> 7);
            cpu.accumulator <<= 1;

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // OR accumulator with absolute addressing mode
        // opcode ORA $abs : register a = register a | value in address abs
        // sets the zero and negative flags
        0x0D => {
            cpu.accumulator |= readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Arithmetic shift left with absolute addressing mode
        // opcode ASL $abs : stores (value in address abs << 1) in address abs
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0x0E => {
            const address = readAbs(cpu);
            const absolute = readU8(&cpu.ram, address);

            const result = absolute << 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on result plus with relative addressing mode
        // opcode BPL #rel : branches to address (program counter + 2 +/- rel) when the negative bit is 0
        0x10 => branch(cpu, cpu.processor_status.negative),

        // OR accumulator with indirect indexed addressing mode
        // opcode ORA ($zp),y : register a = register a | value in ((address at page 0 and address zp) + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x11 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator |= readU8(&cpu.ram, zero_page +% cpu.index_y);
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // OR accumulator with x indexed zero page addressing mode
        // opcode ORA $zp,x : register a = register a | value in page 0 and address (zp + register x)
        // sets the zero and negative flags
        0x15 => {
            cpu.accumulator |= readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Arithmetic shift left with x indexed zero page addressing mode
        // opcode ASL $zp,x : stores (value in page 0 and address (zp + register x) << 1) in the read address
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0x16 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address);

            const result = zero_page_x << 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page_x >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Clear carry flag with implied addressing mode
        // opcode CLC : clears the processor status carry bit
        0x18 => {
            cpu.processor_status.carry = 0;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // OR accumulator with y indexed absolute addressing mode
        // opcode ORA $abs,y : register a = register a | value in address (abs + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x19 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            cpu.accumulator |= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // OR accumulator with x indexed absolute addressing mode
        // opcode ORA $abs,x : register a = register a | value in address (abs + register x)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0x1D => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            cpu.accumulator |= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Arithmetic shift left with x indexed absolute addressing mode
        // opcode ASL $abs,x : stores (value in address (abs + register x) << 1) in address (abs + register x)
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0x1E => {
            const address = readAbs(cpu) +% cpu.index_x;
            const absolute_x = readU8(&cpu.ram, address);

            const result = absolute_x << 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute_x >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Jump to subroutine with absolute addressing mode
        // opcode JSR $abs : jumps to function at address abs
        // stores (program counter + 2) at page 1 and before the stack pointer
        // stack pointer = stack pointer - 2
        0x20 => {
            writeU16(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer -% 1), cpu.program_counter);
            cpu.stack_pointer -%= 2;
            cpu.program_counter = readAbs(cpu);
            cpu.cycles += 6;
        },

        // AND accumulator with indexed indirect addressing mode
        // opcode AND ($zp,x) : register a = register a & value in (address at page 0 and address (zp + register x))
        // sets the zero and negative flags
        0x21 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator &= readU8(&cpu.ram, zero_page_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Test bits in memory with accumulator with zero page addressing mode
        // opcode BIT $zp : _ = register a & value in address zp
        // sets the zero flag if the result is 0
        // the negative bit is set to the highest bit of zp
        // the overflow bit is set to the second highest big of zp
        0x24 => {
            const zero_page = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.accumulator & zero_page == 0) 1 else 0;
            cpu.processor_status.negative = if (zero_page & 0x80 != 0) 1 else 0;
            cpu.processor_status.overflow = if (zero_page & 0x40 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // AND accumulator with zero page addressing mode
        // opcode AND $zp : register a = register a & value in address zp
        // sets the zero and negative flags
        0x25 => {
            cpu.accumulator &= readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Rotate left with zero page addressing mode
        // opcode ROL $zp : stores (value in address zp <<(rotate) 1) in address zp
        // sets the lowest result bit to the carry bit
        // sets the carry bit to the highest bit
        // add two extra cycles for reading and writing
        0x26 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address);

            const result = (zero_page << 1) | cpu.processor_status.carry;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Pull processor status from stack with implied addressing mode
        // opcode PLP : loads value in page 1 and after the stack pointer in the processor status
        // sets the unused and break bits
        // stack pointer = stack pointer + 1
        0x28 => {
            var processor_status: ProcessorStatus = @fromBackingInt(readU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer +% 1)));
            processor_status.ONE = 1;
            processor_status.break_command = 1;
            cpu.processor_status = processor_status;

            cpu.stack_pointer +%= 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 4;
        },

        // AND accumulator with immediate addressing mode
        // opcode AND #imm : register a = register a & imm
        // sets the zero and negative flags
        0x29 => {
            cpu.accumulator &= readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Rotate left with accumulator addressing mode
        // opcode ROL A : register a = register a <<(rotate) 1
        // sets the lowest result bit to the carry bit
        // sets the carry bit to the highest bit
        // sets the zero and negative flags
        0x2A => {
            const carry: u1 = @truncate(cpu.accumulator >> 7);
            cpu.accumulator <<= 1;
            cpu.accumulator |= cpu.processor_status.carry;

            cpu.processor_status.carry = carry;
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Test bits in memory with accumulator with absolute addressing mode
        // opcode BIT $abs : _ = register a & value in address abs
        // sets the zero flag if the result is 0
        // the negative bit is set to the highest bit of abs
        // the overflow bit is set to the second highest big of abs
        0x2C => {
            const absolute = readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.accumulator & absolute == 0) 1 else 0;
            cpu.processor_status.negative = if (absolute & 0x80 != 0) 1 else 0;
            cpu.processor_status.overflow = if (absolute & 0x40 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // AND accumulator with absolute addressing mode
        // opcode AND $abs : register a = register a & value in address abs
        // sets the zero and negative flags
        0x2D => {
            cpu.accumulator &= readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Rotate left with absolute addressing mode
        // opcode ROL $abs : stores (value in address abs <<(rotate) 1) in address abs
        // sets the lowest result bit to the carry bit
        // sets the carry bit to the highest bit
        // add two extra cycles for reading and writing
        0x2E => {
            const address = readAbs(cpu);
            const absolute = readU8(&cpu.ram, address);

            const result = (absolute << 1) | cpu.processor_status.carry;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on result minus with relative addressing mode
        // opcode BMI #rel : branches to address (program counter + 2 +/- rel) when the negative bit is 1
        0x30 => branch(cpu, ~cpu.processor_status.negative),

        // AND accumulator with indirect indexed addressing mode
        // opcode AND ($zp),y : register a = register a & value in ((address at page 0 and address zp) + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x31 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator &= readU8(&cpu.ram, zero_page +% cpu.index_y);
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // AND accumulator with x indexed zero page addressing mode
        // opcode AND $zp,x : register a = register a & value in page 0 and address (zp + register x)
        // sets the zero and negative flags
        0x35 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.accumulator &= readU8(&cpu.ram, zero_page +% cpu.index_x);

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Rotate left with x indexed zero page addressing mode
        // opcode ROL $zp,x : stores (value in page 0 and address (zp + register x) <<(rotate) 1) in the read address
        // sets the lowest result bit to the carry bit
        // sets the carry bit to the highest bit
        // add three extra cycles for reading and writing
        0x36 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address);

            const result = (zero_page_x << 1) | cpu.processor_status.carry;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page_x >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Set carry flag with implied addressing mode
        // opcode SEC : sets the processor status carry bit
        0x38 => {
            cpu.processor_status.carry = 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // AND accumulator with y indexed absolute addressing mode
        // opcode AND $abs,y : register a = register a & value in address (abs + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x39 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            cpu.accumulator &= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // AND accumulator with x indexed absolute addressing mode
        // opcode AND $abs,x : register a = register a & value in address (abs + register x)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0x3D => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            cpu.accumulator &= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Rotate left with x indexed absolute addressing mode
        // opcode ROL $abs,x : stores (value in address (abs + register x) <<(rotate) 1) in address (abs + register x)
        // sets the lowest result bit to the carry bit
        // sets the carry bit to the highest bit
        // add three extra cycles for reading and writing
        0x3E => {
            const address = readAbs(cpu) +% cpu.index_x;
            const absolute_x = readU8(&cpu.ram, address);

            const result = (absolute_x << 1) | cpu.processor_status.carry;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute_x >> 7);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Return from interrupt with implied addressing mode
        // opcode RTI : restores program counter and processor status from before the interrupt
        // loads value in page 1 and after the stack pointer in the processor status
        // sets the unused and break bits
        // loads address at page 1 and after the processor status in the program counter
        // stack pointer = stack pointer + 3
        0x40 => {
            var processor_status: ProcessorStatus = @fromBackingInt(readU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer +% 1)));
            processor_status.ONE = 1;
            processor_status.break_command = 1;
            cpu.processor_status = processor_status;

            cpu.stack_pointer +%= 3;
            cpu.program_counter = readU16(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer -% 1));
            cpu.cycles += 6;
        },

        // Exclusive OR accumulator with indexed indirect addressing mode
        // opcode EOR ($zp,x) : register a = register a ^ value in (address at page 0 and address (zp + register x))
        // sets the zero and negative flags
        0x41 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator ^= readU8(&cpu.ram, zero_page_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Exclusive OR accumulator with zero page addressing mode
        // opcode EOR $zp : register a = register a ^ value in address zp
        // sets the zero and negative flags
        0x45 => {
            cpu.accumulator ^= readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Logical shift right with zero page addressing mode
        // opcode LSR $zp : stores (value in address zp >> 1) in address zp
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0x46 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address);

            const result = zero_page >> 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Push accumulator on stack with implied addressing mode
        // opcode PHA : stores register a in page 1 and the stack pointer
        // stack pointer = stack pointer - 1
        0x48 => {
            writeU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer), cpu.accumulator);
            cpu.stack_pointer -%= 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 3;
        },

        // Exclusive OR accumulator with immediate addressing mode
        // opcode EOR #imm : register a = register a ^ imm
        // sets the zero and negative flags
        0x49 => {
            cpu.accumulator ^= readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Logical shift right with accumulator addressing mode
        // opcode LSR A : register a = register a >> 1
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        0x4A => {
            cpu.processor_status.carry = @truncate(cpu.accumulator);
            cpu.accumulator >>= 1;

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Jump to new location with absolute addressing mode
        // opcode JMP $abs : jumps to address abs
        0x4C => {
            cpu.program_counter = readAbs(cpu);
            cpu.cycles += 3;
        },

        // Exclusive OR accumulator with absolute addressing mode
        // opcode EOR $abs : register a = register a ^ value in address abs
        // sets the zero and negative flags
        0x4D => {
            cpu.accumulator ^= readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Logical shift right with absolute addressing mode
        // opcode LSR $abs : stores (value in address abs >> 1) in address abs
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0x4E => {
            const address = readAbs(cpu);
            const absolute = readU8(&cpu.ram, address);

            const result = absolute >> 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on overflow clear with relative addressing mode
        // opcode BVC #rel : branches to address (program counter + 2 +/- rel) when the overflow bit is 0
        0x50 => branch(cpu, cpu.processor_status.overflow),

        // Exclusive OR accumulator with indirect indexed addressing mode
        // opcode EOR ($zp),y : register a = register a ^ value in ((address at page 0 and address zp) + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x51 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator ^= readU8(&cpu.ram, zero_page +% cpu.index_y);
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // Exclusive OR accumulator with x indexed zero page addressing mode
        // opcode EOR $zp,x : register a = register a ^ value in page 0 and address (zp + register x)
        // sets the zero and negative flags
        0x55 => {
            cpu.accumulator ^= readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Logical shift right with x indexed zero page addressing mode
        // opcode LSR $zp,x : stores (value in page 0 and address (zp + register x) >> 1) in the read address
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0x56 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address);

            const result = zero_page_x >> 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page_x);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Clear interrupt disable status with implied addressing mode
        // opcode CLI : clears the processor status interrupt disable bit
        0x58 => {
            cpu.processor_status.interrupt_disable = 0;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Exclusive OR accumulator with y indexed absolute addressing mode
        // opcode EOR $abs,y : register a = register a ^ value in address (abs + register y)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0x59 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            cpu.accumulator ^= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Exclusive OR accumulator with x indexed absolute addressing mode
        // opcode EOR $abs,x : register a = register a ^ value in address (abs + register x)
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0x5D => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            cpu.accumulator ^= readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Logical shift right with x indexed absolute addressing mode
        // opcode LSR $abs,x : stores (value in address (abs + register x) >> 1) in address (abs + register x)
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0x5E => {
            const address = readAbs(cpu) +% cpu.index_x;
            const absolute_x = readU8(&cpu.ram, address);

            const result = absolute_x >> 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute_x);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Return from subroutine with implied addressing mode
        // opcode RTS : loads (address at page 1 and after the stack pointer + 1) in the program counter
        // stack pointer = stack pointer + 2
        0x60 => {
            cpu.stack_pointer +%= 2;
            cpu.program_counter = readU16(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer -% 1)) +% 1;
            cpu.cycles += 6;
        },

        // Add accumulator with carry with indexed indirect addressing mode
        // opcode ADC ($zp,x) : register a = register a + value in (address at page 0 and address (zp + register x)) + carry bit
        0x61 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            addWithCarry(cpu, readU8(&cpu.ram, zero_page_x));
            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Add accumulator with carry with zero page addressing mode
        // opcode ADC $zp : register a = register a + value in address zp + carry bit
        0x65 => {
            addWithCarry(cpu, readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1)));
            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Rotate right with zero page addressing mode
        // opcode ROR $zp : stores (value in address zp >>(rotate) 1) in address zp
        // sets the highest result bit to the carry bit
        // sets the carry bit to the lowest bit
        // add two extra cycles for reading and writing
        0x66 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address);

            const result = (zero_page >> 1) | (@as(u8, cpu.processor_status.carry) << 7);
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Pull accumulator from stack with implied addressing mode
        // opcode PLA : loads value in page 1 and after the stack pointer in register a
        // stack pointer = stack pointer + 1
        // sets the zero and negative flags
        0x68 => {
            cpu.stack_pointer +%= 1;
            cpu.accumulator = readU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer));

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 4;
        },

        // Add accumulator with carry with immediate addressing mode
        // opcode ADC #imm : register a = register a + imm + carry bit
        0x69 => {
            addWithCarry(cpu, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Rotate right with accumulator addressing mode
        // opcode ROR A : register a = register a >>(rotate) 1
        // sets the highest result bit to the carry bit
        // sets the carry bit to the lowest bit
        // sets the zero and negative flags
        0x6A => {
            const carry: u1 = @truncate(cpu.accumulator);
            cpu.accumulator >>= 1;
            cpu.accumulator |= (@as(u8, cpu.processor_status.carry) << 7);

            cpu.processor_status.carry = carry;
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Jump to new location with indirect addressing mode
        // opcode JMP ($abs) : jumps to address at address abs
        // the high address must be read from the same page as the low address byte
        0x6C => {
            const low_address = readAbs(cpu);
            const high_address = (low_address & 0xFF00) | ((low_address +% 1) & 0xFF);

            cpu.program_counter = readU8(&cpu.ram, low_address) | (@as(u16, readU8(&cpu.ram, high_address)) << 8);
            cpu.cycles += 5;
        },

        // Add accumulator with carry with absolute addressing mode
        // opcode ADC $abs : register a = register a + value in address abs + carry bit
        0x6D => {
            addWithCarry(cpu, readU8(&cpu.ram, readAbs(cpu)));
            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Rotate right with absolute addressing mode
        // opcode ROR $abs : stores (value in address abs >>(rotate) 1) in address abs
        // sets the highest result bit to the carry bit
        // sets the carry bit to the lowest bit
        // add two extra cycles for reading and writing
        0x6E => {
            const address = readAbs(cpu);
            const absolute = readU8(&cpu.ram, address);

            const result = (absolute >> 1) | (@as(u8, cpu.processor_status.carry) << 7);
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on overflow set with relative addressing mode
        // opcode BVS #rel : branches to address (program counter + 2 +/- rel) when the overflow bit is 1
        0x70 => branch(cpu, ~cpu.processor_status.overflow),

        // Add accumulator with carry with indirect indexed addressing mode
        // opcode ADC ($zp),y : register a = register a + value in ((address at page 0 and address zp) + register y) + carry bit
        // add another cycle if address low overflows when adding register y
        0x71 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            addWithCarry(cpu, readU8(&cpu.ram, zero_page +% cpu.index_y));
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // Add accumulator with carry with x indexed zero page addressing mode
        // opcode ADC $zp,x : register a = register a + value in page 0 and address (zp + register x) + carry bit
        0x75 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            addWithCarry(cpu, readU8(&cpu.ram, zero_page +% cpu.index_x));

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Rotate right with x indexed zero page addressing mode
        // opcode ROR $zp,x : stores (value in page 0 and address (zp + register x) >>(rotate) 1) in the read address
        // sets the highest result bit to the carry bit
        // sets the carry bit to the lowest bit
        // add three extra cycles for reading and writing
        0x76 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address);

            const result = (zero_page_x >> 1) | (@as(u8, cpu.processor_status.carry) << 7);
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(zero_page_x);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Set interrupt disable status with implied addressing mode
        // opcode SEI : sets the processor status interrupt disable bit
        0x78 => {
            cpu.processor_status.interrupt_disable = 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Add accumulator with carry with y indexed absolute addressing mode
        // opcode ADC $abs,y : register a = register a + value in address (abs + register y) + carry bit
        // add another cycle if address low overflows when adding register y
        0x79 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            addWithCarry(cpu, readU8(&cpu.ram, address));
            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Add accumulator with carry with x indexed absolute addressing mode
        // opcode ADC $abs,x : register a = register a + value in address (abs + register x) + carry bit
        // add another cycle if address low overflows when adding register x
        0x7D => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            addWithCarry(cpu, readU8(&cpu.ram, address));
            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Rotate right with x indexed absolute addressing mode
        // opcode ROR $abs,x : stores (value in address (abs + register x) >>(rotate) 1) in address (abs + register x)
        // sets the highest result bit to the carry bit
        // sets the carry bit to the lowest bit
        // add three extra cycles for reading and writing
        0x7E => {
            const address = readAbs(cpu) +% cpu.index_x;
            const absolute_x = readU8(&cpu.ram, address);

            const result = (absolute_x >> 1) | (@as(u8, cpu.processor_status.carry) << 7);
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.carry = @truncate(absolute_x);
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Store accumulator with indexed indirect addressing mode
        // opcode STA ($zp,x) : stores register a in (address at page 0 and address (zp + register x))
        0x81 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            writeU8(&cpu.ram, zero_page_x, cpu.accumulator);
            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Store index y with zero page addressing mode
        // opcode STY $zp : stores register y in address zp
        0x84 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1), cpu.index_y);
            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Store accumulator with zero page addressing mode
        // opcode STA $zp : stores register a in address zp
        0x85 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1), cpu.accumulator);
            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Store index x with zero page addressing mode
        // opcode STX $zp : stores register x in address zp
        0x86 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1), cpu.index_x);
            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Decrement register y with implied addressing mode
        // opcode DEY : register y = register y - 1
        // sets the zero and negative flags
        0x88 => {
            cpu.index_y -%= 1;
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Transfer index x to accumulator with implied addressing mode
        // opcode TXA : register x = register a
        // sets the zero and negative flags
        0x8A => {
            cpu.accumulator = cpu.index_x;
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Store index y with absolute addressing mode
        // opcode STY $abs : stores register y in address abs
        0x8C => {
            writeU8(&cpu.ram, readAbs(cpu), cpu.index_y);
            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Store accumulator with absolute addressing mode
        // opcode STA $abs : stores register a in address abs
        0x8D => {
            writeU8(&cpu.ram, readAbs(cpu), cpu.accumulator);
            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Store index x with absolute addressing mode
        // opcode STX $abs : stores register x in address abs
        0x8E => {
            writeU8(&cpu.ram, readAbs(cpu), cpu.index_x);
            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Branch on carry clear with relative addressing mode
        // opcode BCC #rel : branches to address (program counter + 2 +/- rel) when the carry bit is 0
        0x90 => branch(cpu, cpu.processor_status.carry),

        // Store accumulator with indirect indexed addressing mode
        // opcode STA ($zp),y : stores register a in ((address at page 0 and address zp) + register y)
        // add an extra cycle for writing
        0x91 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            writeU8(&cpu.ram, zero_page +% cpu.index_y, cpu.accumulator);
            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Store index y with x indexed zero page addressing mode
        // opcode STY $zp,x : stores register y in page 0 and address (zp + register x)
        0x94 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x, cpu.index_y);
            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Store accumulator with x indexed zero page addressing mode
        // opcode STA $zp,x : stores register a in page 0 and address (zp + register x)
        0x95 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x, cpu.accumulator);
            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Store index x with y indexed zero page addressing mode
        // opcode STX $zp,y : stores register x in page 0 and address (zp + register y)
        0x96 => {
            writeU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_y, cpu.index_x);
            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Transfer index y to accumulator with implied addressing mode
        // opcode TYA : register a = register y
        // sets the zero and negative flags
        0x98 => {
            cpu.accumulator = cpu.index_y;
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Store accumulator with y indexed absolute addressing mode
        // opcode STA $abs,y : stores register a in address (abs + register y)
        // add an extra cycle for writing
        0x99 => {
            writeU8(&cpu.ram, readAbs(cpu) +% cpu.index_y, cpu.accumulator);
            cpu.program_counter +%= 3;
            cpu.cycles += 5;
        },

        // Transfer index x to stack pointer with implied address mode
        // opcode TXS : stack pointer = register x
        0x9A => {
            cpu.stack_pointer = cpu.index_x;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Store accumulator with x indexed absolute addressing mode
        // opcode STA $abs,x : stores register a in address (abs + register x)
        // add an extra cycle for writing
        0x9D => {
            writeU8(&cpu.ram, readAbs(cpu) +% cpu.index_x, cpu.accumulator);
            cpu.program_counter +%= 3;
            cpu.cycles += 5;
        },

        // Load index y with immediate addressing mode
        // opcode LDY #imm : loads imm in register y
        // sets the zero and negative flags
        0xA0 => {
            cpu.index_y = readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Load accumulator with indexed indirect addressing mode
        // opcode LDA ($zp,x) : loads value in (address at page 0 and address (zp + register x))
        // sets the zero and negative flags
        0xA1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator = readU8(&cpu.ram, zero_page_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Load index x with immediate addressing mode
        // opcode LDX #imm : loads imm in register x
        // sets the zero and negative flags
        0xA2 => {
            cpu.index_x = readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Load index y with zero page addressing mode
        // opcode LDY $zp : loads value in address zp in register y
        // sets the zero and negative flags
        0xA4 => {
            cpu.index_y = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Load accumulator with zero page addressing mode
        // opcode LDA $zp : loads value in address zp in register a
        // sets the zero and negative flags
        0xA5 => {
            cpu.accumulator = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Load index x with zero page addressing mode
        // opcode LDX $zp : loads value in address zp in register x
        // sets the zero and negative flags
        0xA6 => {
            cpu.index_x = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Transfer accumulator to index y with implied addressing mode
        // opcode TAY : register y = register a
        // sets the zero and negative flags
        0xA8 => {
            cpu.index_y = cpu.accumulator;
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Load accumulator with immediate addressing mode
        // opcode LDA #imm : loads imm in register a
        // sets the zero and negative flags
        0xA9 => {
            cpu.accumulator = readU8(&cpu.ram, cpu.program_counter +% 1);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Transfer accumulator to index x with implied addressing mode
        // opcode TAX : register x = register a
        // sets the zero and negative flags
        0xAA => {
            cpu.index_x = cpu.accumulator;
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Load index y with absolute addressing mode
        // opcode LDY $abs : loads value in address abs in register y
        // sets the zero and negative flags
        0xAC => {
            cpu.index_y = readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Load accumulator with absolute addressing mode
        // opcode LDA $abs : loads value in address abs in register a
        // sets the zero and negative flags
        0xAD => {
            cpu.accumulator = readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Load index x with absolute addressing mode
        // opcode LDX $abs : loads value in address abs in register x
        // sets the zero and negative flags
        0xAE => {
            cpu.index_x = readU8(&cpu.ram, readAbs(cpu));
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Branch on carry set with relative addressing mode
        // opcode BCS #rel : branches to address (program counter + 2 +/- rel) when the carry bit is 1
        0xB0 => branch(cpu, ~cpu.processor_status.carry),

        // Load accumulator with indirect indexed addressing mode
        // opcode LDA ($zp),y : loads value in ((address at page 0 and address zp) + register y) in register a
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0xB1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            cpu.accumulator = readU8(&cpu.ram, zero_page +% cpu.index_y);
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // Load index y with x indexed zero page addressing mode
        // opcode LDY $zp,x : loads value in page 0 and address (zp + register x) in register y
        // sets the zero and negative flags
        0xB4 => {
            cpu.index_y = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x);
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Load accumulator with x indexed zero page addressing mode
        // opcode LDA $zp,x : loads value in page 0 and address (zp + register x) in register a
        // sets the zero and negative flags
        0xB5 => {
            cpu.accumulator = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Load index x with y indexed zero page addressing mode
        // opcode LDX $zp,y : loads value in page 0 and address (zp + register y) in register x
        // sets the zero and negative flags
        0xB6 => {
            cpu.index_x = readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_y);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Clear overflow flag with implied addressing mode
        // opcode CLV : clears the processor status overflow bit
        0xB8 => {
            cpu.processor_status.overflow = 0;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Load accumulator with y indexed absolute addressing mode
        // opcode LDA $abs,y : loads value in address (abs + register y) in register a
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0xB9 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            cpu.accumulator = readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Transfer stack pointer to index x with implied address mode
        // opcode TSX : loads value in page 1 and the stack pointer in register x
        // sets the zero and negative flags
        0xBA => {
            cpu.index_x = readU8(&cpu.ram, 0x100 | @as(u16, cpu.stack_pointer));
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Load index y with x indexed absolute addressing mode
        // opcode LDY $abs,x : loads value in address (abs + register x) in register y
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0xBC => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            cpu.index_y = readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Load accumulator with x indexed absolute addressing mode
        // opcode LDA $abs,x : loads value in address (abs + register x) in register a
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0xBD => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            cpu.accumulator = readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.accumulator == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.accumulator & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Load index x with y indexed absolute addressing mode
        // opcode LDX $abs,y : loads value in address (abs + register y) in register x
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0xBE => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            cpu.index_x = readU8(&cpu.ram, address);
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Compare register y with immediate addressing mode
        // opcode CPY #imm : _ = register y - imm
        // sets the carry flag when register y >= imm
        // sets the zero and negative flags
        0xC0 => {
            const result, const carry = @subWithOverflow(cpu.index_y, readU8(&cpu.ram, cpu.program_counter +% 1));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Compare accumulator with indexed indirect addressing mode
        // opcode CMP ($zp,x) : _ = register a - value in (address at page 0 and address (zp + register x))
        // sets the carry flag when register a >= compared value
        // sets the zero and negative flags
        0xC1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);
            const result, const carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, zero_page_x));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Compare register y with zero page addressing mode
        // opcode CPY $zp : _ = register y - value in address zp
        // sets the carry flag when register y >= value in address zp
        // sets the zero and negative flags
        0xC4 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result, const carry = @subWithOverflow(cpu.index_y, readU8(&cpu.ram, zero_page));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Compare accumulator with zero page addressing mode
        // opcode CMP $zp : _ = register a - value in address zp
        // sets the carry flag when register a >= value in address zp
        // sets the zero and negative flags
        0xC5 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result, const carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, zero_page));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Decrement memory with zero page addressing mode
        // opcode DEC $zp : stores (value in address zp - 1) in address zp
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0xC6 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result = readU8(&cpu.ram, address) -% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Increment register y with implied addressing mode
        // opcode INY : register y = register y + 1
        // sets the zero and negative flags
        0xC8 => {
            cpu.index_y +%= 1;
            cpu.processor_status.zero = if (cpu.index_y == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_y & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Compare accumulator with immediate addressing mode
        // opcode CMP #imm : _ = register a - imm
        // sets the carry flag when register a >= imm
        // sets the zero and negative flags
        0xC9 => {
            const result, const carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, cpu.program_counter +% 1));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Decrement register x with implied addressing mode
        // opcode DEX : register x = register x - 1
        // sets the zero and negative flags
        0xCA => {
            cpu.index_x -%= 1;
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Compare register y with absolute addressing mode
        // opcode CPY $abs : _ = register y - value in address abs
        // sets the carry flag when register y >= value in address abs
        // sets the zero and negative flags
        0xCC => {
            const result, const carry = @subWithOverflow(cpu.index_y, readU8(&cpu.ram, readAbs(cpu)));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Compare accumulator with absolute addressing mode
        // opcode CMP $abs : _ = register a - value in address abs
        // sets the carry flag when register a >= value in address abs
        // sets the zero and negative flags
        0xCD => {
            const result, const carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, readAbs(cpu)));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Decrement memory with absolute addressing mode
        // opcode DEC $abs : stores (value in address abs - 1) in address abs
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0xCE => {
            const address = readAbs(cpu);
            const result = readU8(&cpu.ram, address) -% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on result not zero with relative addressing mode
        // opcode BNE #rel : branches to address (program counter + 2 +/- rel) when the zero bit is 0
        0xD0 => branch(cpu, cpu.processor_status.zero),

        // Compare accumulator with indirect indexed addressing mode
        // opcode CMP ($zp),y : _ = register a - value in ((address at page 0 and address zp) + register y)
        // sets the carry flag when register a >= compared value
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0xD1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            const result, const cmp_carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, zero_page +% cpu.index_y));
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.processor_status.carry = ~cmp_carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // Compare accumulator with x indexed zero page addressing mode
        // opcode CMP $zp,x : _ = register a - value in page 0 and address (zp + register x)
        // sets the carry flag when register a >= compared value
        // sets the zero and negative flags
        0xD5 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result, const carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, zero_page +% cpu.index_x));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Decrement memory with x indexed zero page addressing mode
        // opcode DEC $zp,x : stores (value in page 0 and address (zp + register x) - 1) in the read address
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0xD6 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const result = readU8(&cpu.ram, address) -% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Clear decimal mode with implied addressing mode
        // opcode CLD : clears the processor status decimal bit
        0xD8 => {
            cpu.processor_status.decimal_mode = 0;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Compare accumulator with y indexed absolute addressing mode
        // opcode CMP $abs,x : _ = register a - value in address (abs + register y)
        // sets the carry flag when register a >= compared value
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register y
        0xD9 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            const result, const cmp_carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, address));
            cpu.processor_status.carry = ~cmp_carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Compare accumulator with x indexed absolute addressing mode
        // opcode CMP $abs,x : _ = register a - value in address (abs + register x)
        // sets the carry flag when register a >= compared value
        // sets the zero and negative flags
        // add another cycle if address low overflows when adding register x
        0xDD => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            const result, const cmp_carry = @subWithOverflow(cpu.accumulator, readU8(&cpu.ram, address));
            cpu.processor_status.carry = ~cmp_carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Decrement memory with x indexed absolute addressing mode
        // opcode DEC $abs,x : stores (value in address (abs + register x) - 1) in address (abs + register x)
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0xDE => {
            const address = readAbs(cpu) +% cpu.index_x;
            const result = readU8(&cpu.ram, address) -% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Compare register x with immediate addressing mode
        // opcode CPX #imm : _ = register x - imm
        // sets the carry flag when register x >= imm
        // sets the zero and negative flags
        0xE0 => {
            const result, const carry = @subWithOverflow(cpu.index_x, readU8(&cpu.ram, cpu.program_counter +% 1));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // Subtract accumulator with carry with indexed indirect addressing mode
        // opcode SBC ($zp,x) : register a = register a + (~value in (address at page 0 and address (zp + register x)) + carry bit)
        0xE1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const zero_page_x = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            subtractWithCarry(cpu, readU8(&cpu.ram, zero_page_x));
            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Compare register x with zero page addressing mode
        // opcode CPX $zp : _ = register x - value in address zp
        // sets the carry flag when register x >= value in address zp
        // sets the zero and negative flags
        0xE4 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result, const carry = @subWithOverflow(cpu.index_x, readU8(&cpu.ram, zero_page));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Subtract accumulator with carry with zero page addressing mode
        // opcode SBC $zp : register a = register a + (~value in address zp + carry bit)
        0xE5 => {
            subtractWithCarry(cpu, readU8(&cpu.ram, readU8(&cpu.ram, cpu.program_counter +% 1)));
            cpu.program_counter +%= 2;
            cpu.cycles += 3;
        },

        // Increment memory with zero page addressing mode
        // opcode INC $zp : stores (value in address zp + 1) in address zp
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0xE6 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const result = readU8(&cpu.ram, address) +% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 5;
        },

        // Increment register x with implied addressing mode
        // opcode INX : register x = register x + 1
        // sets the zero and negative flags
        0xE8 => {
            cpu.index_x +%= 1;
            cpu.processor_status.zero = if (cpu.index_x == 0) 1 else 0;
            cpu.processor_status.negative = if (cpu.index_x & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Subtract accumulator with carry with immediate addressing mode
        // opcode SBC #imm : register a = register a + (~imm + carry bit)
        0xE9 => {
            subtractWithCarry(cpu, readU8(&cpu.ram, cpu.program_counter +% 1));
            cpu.program_counter +%= 2;
            cpu.cycles += 2;
        },

        // No operation with implied addressing mode
        // opcode NOP : _
        0xEA => {
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Compare register x with absolute addressing mode
        // opcode CPX $abs : _ = register x - value in address abs
        // sets the carry flag when register x >= value in address abs
        // sets the zero and negative flags
        0xEC => {
            const result, const carry = @subWithOverflow(cpu.index_x, readU8(&cpu.ram, readAbs(cpu)));

            cpu.processor_status.carry = ~carry;
            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Subtract accumulator with carry with absolute addressing mode
        // opcode SBC $abs : register a = register a + (~value in address abs + carry bit)
        0xED => {
            subtractWithCarry(cpu, readU8(&cpu.ram, readAbs(cpu)));
            cpu.program_counter +%= 3;
            cpu.cycles += 4;
        },

        // Increment memory with absolute addressing mode
        // opcode INC $abs : stores (value in address abs + 1) in address abs
        // sets the zero and negative flags
        // add two extra cycles for reading and writing
        0xEE => {
            const address = readAbs(cpu);
            const result = readU8(&cpu.ram, address) +% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 6;
        },

        // Branch on result zero with relative addressing mode
        // opcode BEQ #rel : branches to address (program counter + 2 +/- rel) when the zero bit is 1
        0xF0 => branch(cpu, ~cpu.processor_status.zero),

        // Subtract accumulator with carry with indirect indexed addressing mode
        // opcode SBC ($zp),y : register a = register a + (~value in ((address at page 0 and address zp) + register y) + carry bit)
        // add another cycle if address low overflows when adding register y
        0xF1 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1);
            const zero_page = readU8(&cpu.ram, address) | (@as(u16, readU8(&cpu.ram, address +% 1)) << 8);

            subtractWithCarry(cpu, readU8(&cpu.ram, zero_page +% cpu.index_y));
            _, const carry = @addWithOverflow(@as(u8, @truncate(zero_page)), cpu.index_y);

            cpu.program_counter +%= 2;
            cpu.cycles += if (carry == 0) 5 else 6;
        },

        // Subtract accumulator with carry with x indexed zero page addressing mode
        // opcode SBC $zp,x : register a = register a + (~value in page 0 and address (zp + register x) + carry bit)
        0xF5 => {
            const zero_page = readU8(&cpu.ram, cpu.program_counter +% 1);
            subtractWithCarry(cpu, readU8(&cpu.ram, zero_page +% cpu.index_x));

            cpu.program_counter +%= 2;
            cpu.cycles += 4;
        },

        // Increment memory with x indexed zero page addressing mode
        // opcode INC $zp,x : stores (value in page 0 and address (zp + register x) + 1) in the read address
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0xF6 => {
            const address = readU8(&cpu.ram, cpu.program_counter +% 1) +% cpu.index_x;
            const result = readU8(&cpu.ram, address) +% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 2;
            cpu.cycles += 6;
        },

        // Set decimal mode with implied addressing mode
        // opcode SED : sets the processor status decimal bit
        0xF8 => {
            cpu.processor_status.decimal_mode = 1;
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },

        // Subtract accumulator with carry with y indexed absolute addressing mode
        // opcode SBC $abs,y : register a = register a + (~value in address (abs + register y) + carry bit)
        // add another cycle if address low overflows when adding register y
        0xF9 => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_y;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_y);

            subtractWithCarry(cpu, readU8(&cpu.ram, address));
            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Subtract accumulator with carry with x indexed absolute addressing mode
        // opcode SBC $abs,x : register a = register a + (~value in address (abs + register x) + carry bit)
        // add another cycle if address low overflows when adding register x
        0xFD => {
            const absolute = readAbs(cpu);
            const address = absolute +% cpu.index_x;
            _, const carry = @addWithOverflow(@as(u8, @truncate(absolute)), cpu.index_x);

            subtractWithCarry(cpu, readU8(&cpu.ram, address));
            cpu.program_counter +%= 3;
            cpu.cycles += if (carry == 0) 4 else 5;
        },

        // Increment memory with x indexed absolute addressing mode
        // opcode INC $abs,x : stores (value in address (abs + register x) + 1) in address (abs + register x)
        // sets the zero and negative flags
        // add three extra cycles for reading and writing
        0xFE => {
            const address = readAbs(cpu) +% cpu.index_x;
            const result = readU8(&cpu.ram, address) +% 1;
            writeU8(&cpu.ram, address, result);

            cpu.processor_status.zero = if (result == 0) 1 else 0;
            cpu.processor_status.negative = if (result & 0x80 != 0) 1 else 0;

            cpu.program_counter +%= 3;
            cpu.cycles += 7;
        },

        // Display error message for missing opcode cases
        else => {
            std.debug.print("Opcode {} is not implemented!\n", .{readU8(&cpu.ram, cpu.program_counter)});
            cpu.program_counter +%= 1;
            cpu.cycles += 2;
        },
    }
}
