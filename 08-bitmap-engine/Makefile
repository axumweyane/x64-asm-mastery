include ../common.mk

TARGETS := bitmap bitmap_hard

.PHONY: all clean test debug

all: $(TARGETS)

bitmap: bitmap.o
	$(LD) $(LDFLAGS) $< -o $@

bitmap.o: bitmap.asm
	$(NASM) $(NASMFLAGS) $< -o $@

bitmap_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: gdb --args ./bitmap demo ; (gdb) b bm_popcount"
