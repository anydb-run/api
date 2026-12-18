#ifndef HIO_ROUTE_LOADER_H
#define HIO_ROUTE_LOADER_H
#include <linux/bpf.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>

static int bpf_call(enum bpf_cmd command, union bpf_attr *attr) {
  return syscall(SYS_bpf, command, attr, sizeof *attr);
}
static int new_map(enum bpf_map_type type, unsigned size) {
  union bpf_attr a = {.map_type = type, .key_size = 4, .value_size = 4, .max_entries = size};
  return bpf_call(BPF_MAP_CREATE, &a);
}
static int update(int fd, uint32_t slot, uint32_t value) {
  union bpf_attr a = {.map_fd = fd, .key = (uintptr_t)&slot, .value = (uintptr_t)&value};
  return bpf_call(BPF_MAP_UPDATE_ELEM, &a);
}

extern unsigned char _binary_route_bin_start[], _binary_route_bin_end[];
static int load_program(int active, int sockets) {
  size_t len = _binary_route_bin_end - _binary_route_bin_start;
  if (!len || len % sizeof(struct bpf_insn))
    return -1;
  // The linker embeds writable bytecode. memcpy avoids assuming alignment.
  unsigned seen = 0;
  for (size_t i = 0; i + 16 <= len; i += 8) {
    struct bpf_insn pair[2];
    memcpy(pair, _binary_route_bin_start + i, sizeof pair);
    if (pair[0].code != (BPF_LD | BPF_DW | BPF_IMM) || pair[1].imm != 0x48494f00)
      continue;
    int id = pair[0].imm;
    if (id != 1 && id != 2)
      return -1;
    seen |= id;
    pair[0].src_reg = BPF_PSEUDO_MAP_FD;
    pair[0].imm = id == 1 ? active : sockets;
    pair[1].imm = 0;
    memcpy(_binary_route_bin_start + i, pair, sizeof pair);
  }
  if (seen != 3) {
    fprintf(stderr, "invalid map references\n");
    return -1;
  }
  static char log[65536];
  union bpf_attr a = {.prog_type = BPF_PROG_TYPE_SK_REUSEPORT,
                      .expected_attach_type = BPF_SK_REUSEPORT_SELECT,
                      .insn_cnt = len / sizeof(struct bpf_insn),
                      .insns = (uintptr_t)_binary_route_bin_start,
                      .license = (uintptr_t)"GPL",
                      .log_buf = (uintptr_t)log,
                      .log_size = sizeof log,
                      .log_level = 1};
  int fd = bpf_call(BPF_PROG_LOAD, &a);
  if (fd < 0)
    fprintf(stderr, "verifier: %s\n", log);
  return fd;
}
#endif
