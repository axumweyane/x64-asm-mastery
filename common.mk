# common.mk — shared toolchain flags for the modern-x64-asm lectures.
#
# Usage in a lecture Makefile:
#   include ../common.mk
#   then write the per-target rules.
#
# Targets in lecture Makefiles should follow these conventions:
#   make           build the main project + challenge
#   make clean     remove built binaries and object files
#   make test      run ./test.sh
#   make debug     hint: run with `gdb ./binary`

# ----- toolchain --------------------------------------------------------
NASM     ?= nasm
LD       ?= ld
CC       ?= gcc
GDB      ?= gdb

# ----- flags ------------------------------------------------------------
# -f elf64    : 64-bit ELF object output for Linux
# -g          : emit debug symbols
# -F dwarf    : DWARF debug info format (so gdb resolves source lines)
# -Wall       : enable NASM warnings (style/portability lints)
NASMFLAGS ?= -f elf64 -g -F dwarf -Wall

# 16-bit flat-binary flags for the bootloader lecture (no ELF, no debug).
NASMFLAGS_BIN ?= -f bin

# ld: no PIE by default — keep absolute addresses easy to reason about in gdb.
# Lectures that want PIE override with `LDFLAGS_PIE`.
LDFLAGS      ?= -no-pie
LDFLAGS_PIE  ?= -pie

# C-driver flags for the libc / inline-asm variants.
CFLAGS  ?= -O0 -g -Wall -no-pie -masm=intel
CFLAGS_PIE ?= -O0 -g -Wall -pie -fPIE -masm=intel

# ----- helpers ----------------------------------------------------------
# Color output for test scripts (not used inside make).
COLOR_OK    := \033[32m
COLOR_FAIL  := \033[31m
COLOR_RESET := \033[0m
