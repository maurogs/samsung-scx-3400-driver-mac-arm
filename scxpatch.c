// scxpatch: patches Samsung UPD 3.93 rastertosec so it works under Rosetta on Apple Silicon.
// Dependency-free replacement for patch_rastertosec.py (no Python / lipo needed), used by the .pkg.
//
// Bug: DoPageProcessCMS() calls GeneratePJL() without its 6th argument (copies = argv[4]), so
// GeneratePJL reads garbage from r9. On Intel it happened to be non-NULL; under Rosetta it is
// NULL and the filter crashes in atoi(NULL).
// Fix: redirect that call to a trampoline in unused alignment padding:
//      mov r9, [rbp+0x10] ; jmp GeneratePJL
//
// Works on the original universal (i386 + x86_64) file or on a thin x86_64 file; only the
// x86_64 slice is modified. Re-sign the result afterwards: codesign -f -s - <output>
//
// Usage: scxpatch <original rastertosec> <output>
// Build: clang -O2 -o scxpatch scxpatch.c

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define FAT_MAGIC      0xcafebabeu
#define MH_MAGIC_64    0xfeedfacfu
#define CPU_TYPE_X86_64 0x01000007u

static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[3] << 24 | p[2] << 16 | p[1] << 8 | p[0]; }

struct patch { uint32_t off; uint8_t old[9], new[9]; size_t n; };

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: %s <rastertosec> <output>\n", argv[0]); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    rewind(f);
    uint8_t *b = malloc(size);
    if (!b || fread(b, 1, size, f) != (size_t)size) { fprintf(stderr, "read error\n"); return 1; }
    fclose(f);

    // Find the x86_64 slice.
    uint32_t base = 0;
    if (size >= 8 && be32(b) == FAT_MAGIC) {
        uint32_t n = be32(b + 4), i;
        for (i = 0; i < n; i++) {
            const uint8_t *a = b + 8 + i * 20;
            if (be32(a) == CPU_TYPE_X86_64) { base = be32(a + 8); break; }
        }
        if (i == n) { fprintf(stderr, "no x86_64 slice found\n"); return 1; }
    }
    if (base + 4 > (uint64_t)size || le32(b + base) != MH_MAGIC_64) {
        fprintf(stderr, "not a 64-bit Mach-O x86_64 file\n");
        return 1;
    }

    // __TEXT is mapped at file offset 0 of the slice, vmaddr 0x100000000, so file offset = vmaddr & 0xffffffff.
    const uint32_t CALL = 0x11fa3, CAVE = 0x1b402, GENPJL = 0xdd70;
    int32_t rel_call = (int32_t)(CAVE - (CALL + 7));
    int32_t rel_jmp = (int32_t)(GENPJL - (CAVE + 9));
    struct patch p[2] = {
        // xor eax,eax ; call GeneratePJL  ->  2-byte nop ; call cave
        {CALL, {0x31, 0xc0, 0xe8, 0xc6, 0xbd, 0xff, 0xff}, {0x66, 0x90, 0xe8}, 7},
        // padding  ->  mov r9,[rbp+0x10] ; jmp GeneratePJL
        {CAVE, {0x0f, 0x1f, 0x80, 0x00, 0x00, 0x00, 0x00, 0x0f, 0x1f}, {0x4c, 0x8b, 0x4d, 0x10, 0xe9}, 9},
    };
    memcpy(p[0].new + 3, &rel_call, 4);
    memcpy(p[1].new + 5, &rel_jmp, 4);

    int already = 1;
    for (int i = 0; i < 2; i++) {
        uint8_t *at = b + base + p[i].off;
        if (base + p[i].off + p[i].n > (uint64_t)size) { fprintf(stderr, "file too small\n"); return 1; }
        if (memcmp(at, p[i].new, p[i].n) != 0) already = 0;
    }
    if (!already) {
        for (int i = 0; i < 2; i++) {
            uint8_t *at = b + base + p[i].off;
            if (memcmp(at, p[i].old, p[i].n) != 0) {
                fprintf(stderr, "unexpected bytes at 0x%x: this is not Samsung UPD 3.93 rastertosec\n", p[i].off);
                return 1;
            }
            memcpy(at, p[i].new, p[i].n);
        }
    }

    f = fopen(argv[2], "wb");
    if (!f || fwrite(b, 1, size, f) != (size_t)size || fclose(f) != 0) { perror(argv[2]); return 1; }
    chmod(argv[2], 0755);
    printf(already ? "already patched: %s\n" : "patched: %s\n", argv[2]);
    return 0;
}
