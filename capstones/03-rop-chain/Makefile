include ../../common.mk

# Vulnerable target — built with everything turned off.
# -no-pie:               fixed-address binary so the exploit can hardcode
# -fno-stack-protector:  no canary between buf and saved RIP
# -z noexecstack:        DEP on; we'll demonstrate ROP, not shellcode
# -O0 -g:                un-optimized so the stack layout is predictable
TARGETS := vuln

.PHONY: all clean test

all: $(TARGETS)

vuln: vuln.c gadgets.S
	$(CC) -no-pie -fno-stack-protector -z noexecstack -O0 -g \
	    vuln.c gadgets.S -o $@

test: all
	./test.sh

clean:
	rm -f $(TARGETS)
