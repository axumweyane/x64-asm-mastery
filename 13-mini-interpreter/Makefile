include ../common.mk

TARGETS := postvm postvm_hard

.PHONY: all clean test debug

all: $(TARGETS)

postvm: postvm.o
	$(LD) $(LDFLAGS) $< -o $@

postvm.o: postvm.asm
	$(NASM) $(NASMFLAGS) $< -o $@

postvm_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: echo '3 4 + 5 *' | ./postvm   (-> 35)"
