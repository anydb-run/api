# Linux-only, no libbpf, BTF, kernel source tree or runtime compiler needed.
BPF_CC ?= clang
BPF_TARGET ?= bpfel
OBJCOPY ?= llvm-objcopy
CFLAGS ?= -O2 -Wall -Wextra -Werror
.PHONY: all clean
all: hio-quic-router
route.o: route.bpf.c
	$(BPF_CC) -O2 -Wall -Werror -target $(BPF_TARGET) -I/usr/include/$(shell $(CC) -dumpmachine) -c $< -o $@
route.bin: route.o
	$(OBJCOPY) --only-section=sk_reuseport -O binary $< $@
route-blob.o: route.bin
	$(LD) -r -b binary -o $@ $<
hio-quic-router: router.c control.h loader.h route-blob.o
	$(CC) $(CFLAGS) -Wl,-z,noexecstack router.c route-blob.o -o $@
route-test: route_test.c worker.h control.h
	$(CC) $(CFLAGS) route_test.c -o $@
clean:
	$(RM) route.o route.bin route-blob.o hio-quic-router route-test
