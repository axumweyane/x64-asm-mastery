include ../common.mk

TARGETS := stats stats_hard

.PHONY: all clean test debug

all: $(TARGETS)

stats: stats.o
	$(LD) $(LDFLAGS) $< -o $@

stats.o: stats.asm
	$(NASM) $(NASMFLAGS) $< -o $@

stats_hard: challenge.o
	$(LD) $(LDFLAGS) $< -o $@

challenge.o: challenge.asm
	$(NASM) $(NASMFLAGS) $< -o $@

test: all
	./test.sh

clean:
	rm -f *.o $(TARGETS)

debug:
	@echo "Try: seq 1 100 | ./stats ; seq 1 100 | ./stats_hard"
