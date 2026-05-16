include ../common.mk

TARGETS := flagwatch flagwatch_hard

.PHONY: all clean test debug

all: $(TARGETS)

flagwatch: flagwatch.o
	$(LD) $(LDFLAGS) $< -o $@

flagwatch.o: flagwatch.asm
	$(NASM) $(NASMFLAGS) $< -o $@

flagwatch_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: printf 'set a 0x7fffffffffffffff\\nset b 1\\nadd\\n' | ./flagwatch"
