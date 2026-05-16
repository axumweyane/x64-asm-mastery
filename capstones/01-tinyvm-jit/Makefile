include ../../common.mk

TARGETS := tinyvm

.PHONY: all clean test

all: $(TARGETS)

tinyvm: tinyvm.o
	$(LD) $(LDFLAGS) $< -o $@

tinyvm.o: tinyvm.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)
