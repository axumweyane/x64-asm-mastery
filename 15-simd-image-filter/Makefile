include ../common.mk

TARGETS := imgfilt imgfilt_hard

.PHONY: all clean test debug

all: $(TARGETS)

imgfilt: imgfilt.o
	$(LD) $(LDFLAGS) $< -o $@

imgfilt.o: imgfilt.asm
	$(NASM) $(NASMFLAGS) $< -o $@

imgfilt_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS) *.bmp
