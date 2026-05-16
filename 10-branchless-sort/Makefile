include ../common.mk

TARGETS := bsort bsort_hard

.PHONY: all clean test debug

all: $(TARGETS)

bsort: bsort.o
	$(LD) $(LDFLAGS) $< -o $@

bsort.o: bsort.asm
	$(NASM) $(NASMFLAGS) $< -o $@

bsort_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: ./bsort 64 1000 ; ./bsort_hard 65536 200"
