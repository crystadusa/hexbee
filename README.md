## About
Hexbee is my pet project, which emulates the 6502 CPU at the instruction level. By implementing basic support for multiple systems, starting with the Apple II, it will prove hexbee is advanced enough to run in several environments. My goal is to expand my understanding of how hardware functions, how complex software is managed, and to develop a stepping stone to larger and more powerful devices.

## Command Line Syntax
hexbee \<rom path\>

## Controls
Press "n" to run an instruction.\
Hold "tab" to continually run instructions.

## Build
This command should be ran from the top directory.\
zig build -Doptimize=ReleaseFast

## Useful Links
* Official programming guide: https://dn790003.ca.archive.org/0/items/mos_microcomputers_programming_manual/mos_microcomputers_programming_manual.pdf
* Another programming guide: https://vintageapple.org/apple_ii/pdf/Programming_the_6502_1983.pdf
* Detailed documentation: https://www.nesdev.org/6502_cpu.txt
* Opcode table: https://masswerk.at/6502/6502_instruction_set.html
* Assembler: https://www.masswerk.at/6502/assembler.html
* Cycle tests: https://github.com/SingleStepTests/ProcessorTests/tree/main/6502
* Other resources: https://6502.org
