include ../../common.mk

TARGETS := minidis

.PHONY: all clean test

all: $(TARGETS)

minidis: minidis.o
	$(LD) $(LDFLAGS) $< -o $@

minidis.o: minidis.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)
