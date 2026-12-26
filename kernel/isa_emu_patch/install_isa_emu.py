#!/usr/bin/env python3
"""install_isa_emu.py KERNEL_TREE -- put the instruction emulator (isa_emu.c, isa_emu_core.c) into a kernel source tree.

It becomes part of arch/x86/kernel/fpu, and handle_invalid_op() in arch/x86/kernel/traps.c asks it before it sends SIGILL.
Running it again only refreshes the files. A tree that still holds the emulator from before 2026-12-26 is cleaned first.
"""
import pathlib
import re
import shutil
import sys

HOOK = '''	/*
	 * Dessert: maybe an instruction this processor lacks and isa_emu.c knows. Reading the program's memory may sleep, so
	 * interrupts are on meanwhile; they have to be off again on the way back to user mode.
	 */
	if (user_mode(regs)) {
		bool emulated;

		local_irq_enable();
		emulated = isa_emu_handle_ud(regs);
		local_irq_disable();
		if (emulated)
			return;
	}

'''
DECLARATION = 'bool isa_emu_handle_ud(struct pt_regs *regs);\n'
TRAP = '\tdo_error_trap(regs, 0, "invalid opcode", X86_TRAP_UD, SIGILL,'


def change(path, edit):
    old = path.read_text()
    new = edit(old)
    if new != old:
        path.write_text(new)


def one(text, anchor, where):
    if text.count(anchor) != 1:
        sys.exit(f'install_isa_emu: {where}: "{anchor.strip()}" found {text.count(anchor)} times, expected once')


def traps(text):
    text = re.sub(r'^bool isa_emu_handle_ud\(.*\);\n\n?', '', text, flags=re.M)
    # whatever stands between the start of the function and the trap is an earlier version of the hook
    start = re.search(r'^static inline void handle_invalid_op\(struct pt_regs \*regs\)\n(#endif\n)?\{\n', text, re.M)
    if not start:
        sys.exit('install_isa_emu: traps.c: handle_invalid_op() not found')
    one(text, TRAP, 'traps.c')
    end = text.index(TRAP)
    between = text[start.end():end]
    if end < start.end() or (between.strip() and 'isa_emu_handle_ud' not in between):
        sys.exit('install_isa_emu: traps.c: handle_invalid_op() has code this script does not know')
    text = text[:start.end()] + HOOK + text[end:]
    first = '#ifdef CONFIG_X86_F00F_BUG\nvoid handle_invalid_op('
    one(text, first, 'traps.c')
    return text.replace(first, DECLARATION + '\n' + first)


def makefile(text):
    text = re.sub(r' isa_emu(_core)?\.o', '', text)
    line = re.search(r'^obj-y\b.*\bxstate\.o.*$', text, re.M)
    if not line:
        sys.exit('install_isa_emu: fpu/Makefile: the list with xstate.o not found')
    return text[:line.end()] + ' isa_emu.o isa_emu_core.o' + text[line.end():]


def without_old_tail(text):
    """The old emulator appended functions to core.c and xstate.c, starting at its #include."""
    m = re.search(r'^(#ifndef __PKVM_HYP__\n)?#include "isa_emu\.h"\n', text, re.M)
    return text[:m.start()] if m else text


def main():
    tree = pathlib.Path(sys.argv[1])
    here = pathlib.Path(__file__).resolve().parent
    fpu = tree / 'arch/x86/kernel/fpu'
    for name in ('core.c', 'xstate.c'):
        change(fpu / name, without_old_tail)
    (fpu / 'isa_emu.h').unlink(missing_ok=True)
    for name in ('isa_emu.c', 'isa_emu_core.c', 'isa_emu_core.h'):
        if not (fpu / name).exists() or (fpu / name).read_bytes() != (here / name).read_bytes():
            shutil.copyfile(here / name, fpu / name)
    change(fpu / 'Makefile', makefile)
    change(tree / 'arch/x86/kernel/traps.c', traps)
    print('install_isa_emu: done')


if __name__ == '__main__':
    main()
