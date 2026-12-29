// SPDX-License-Identifier: GPL-2.0-only
/*
 * Reproducible ELF patcher for Yupei's exact nanosic_driver.ko.
 *
 * It implements the source-level C fix documented in
 * SPEC_NANOSIC_SUSPEND_FIX.md without replacing the newer vendor SDK with an
 * older public driver. It intentionally supports one known ELF layout only.
 */
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SUSPEND_CALL 0x7408u
#define RESUME_CALL  0x7634u
#define KEEP_SUSPEND_CALL 0x742cu
#define KEEP_RESUME_CALL  0x7654u
#define A64_BL_PLACEHOLDER 0x94000000u
#define A64_MOV_W0_WZR     0x2a1f03e0u

static void die(const char *msg)
{
    fprintf(stderr, "nanosic-wake-patch: %s: %s\n", msg,
            errno ? strerror(errno) : "verification failed");
    exit(1);
}

static uint32_t get32(const unsigned char *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void put32(unsigned char *p, uint32_t v)
{
    p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24;
}

static unsigned char *section(unsigned char *image, size_t size,
                              Elf64_Ehdr *eh, unsigned index)
{
    Elf64_Shdr *sh;
    if (index >= eh->e_shnum) die("section index out of range");
    sh = (Elf64_Shdr *)(image + eh->e_shoff) + index;
    if (sh->sh_offset > size || sh->sh_size > size - sh->sh_offset)
        die("section outside file");
    return image + sh->sh_offset;
}

int main(int argc, char **argv)
{
    int in, out;
    struct stat st;
    unsigned char *image, *text;
    Elf64_Ehdr *eh;
    Elf64_Shdr *shdr, *text_sh = NULL, *rela_sh = NULL;
    Elf64_Rela *rela;
    size_t i, rela_count;
    unsigned text_index = 0;
    int patched_suspend = 0, patched_resume = 0;

    if (argc != 3) {
        fprintf(stderr, "usage: %s ORIGINAL.ko PATCHED.ko\n", argv[0]);
        return 2;
    }
    in = open(argv[1], O_RDONLY);
    if (in < 0 || fstat(in, &st) < 0) die("open input");
    if (st.st_size != 474256) die("unexpected original size");
    image = malloc((size_t)st.st_size);
    if (!image) die("malloc");
    if (read(in, image, (size_t)st.st_size) != st.st_size) die("read input");
    close(in);

    eh = (Elf64_Ehdr *)image;
    if (memcmp(eh->e_ident, ELFMAG, SELFMAG) ||
        eh->e_ident[EI_CLASS] != ELFCLASS64 ||
        eh->e_ident[EI_DATA] != ELFDATA2LSB ||
        eh->e_machine != EM_AARCH64 || eh->e_type != ET_REL)
        die("unexpected ELF identity");
    if (eh->e_shoff > (size_t)st.st_size ||
        eh->e_shnum > ((size_t)st.st_size - eh->e_shoff) / sizeof(Elf64_Shdr))
        die("invalid section table");

    shdr = (Elf64_Shdr *)(image + eh->e_shoff);
    if (eh->e_shstrndx >= eh->e_shnum) die("invalid shstr index");
    {
        char *names = (char *)section(image, st.st_size, eh, eh->e_shstrndx);
        for (i = 0; i < eh->e_shnum; i++) {
            if (shdr[i].sh_name >= shdr[eh->e_shstrndx].sh_size)
                die("invalid section name");
            if (!strcmp(names + shdr[i].sh_name, ".text")) {
                text_sh = &shdr[i];
                text_index = (unsigned)i;
            }
        }
    }
    if (!text_sh || text_sh->sh_size != 0x11c34) die("unexpected .text");
    for (i = 0; i < eh->e_shnum; i++)
        if (shdr[i].sh_type == SHT_RELA && shdr[i].sh_info == text_index) {
            if (rela_sh) die("multiple .text relocation sections");
            rela_sh = &shdr[i];
        }
    if (!rela_sh || rela_sh->sh_entsize != sizeof(Elf64_Rela))
        die("missing .text relocations");

    text = image + text_sh->sh_offset;
    if (get32(text + SUSPEND_CALL) != A64_BL_PLACEHOLDER ||
        get32(text + RESUME_CALL) != A64_BL_PLACEHOLDER ||
        get32(text + KEEP_SUSPEND_CALL) != A64_BL_PLACEHOLDER ||
        get32(text + KEEP_RESUME_CALL) != A64_BL_PLACEHOLDER)
        die("unexpected call instructions");

    rela = (Elf64_Rela *)(image + rela_sh->sh_offset);
    rela_count = rela_sh->sh_size / sizeof(*rela);
    for (i = 0; i < rela_count; i++) {
        if (rela[i].r_offset == SUSPEND_CALL || rela[i].r_offset == RESUME_CALL) {
            if (ELF64_R_TYPE(rela[i].r_info) != R_AARCH64_CALL26)
                die("target relocation is not CALL26");
            rela[i].r_info = ELF64_R_INFO(ELF64_R_SYM(rela[i].r_info),
                                         R_AARCH64_NONE);
            if (rela[i].r_offset == SUSPEND_CALL) patched_suspend++;
            else patched_resume++;
        }
    }
    if (patched_suspend != 1 || patched_resume != 1)
        die("target relocation count mismatch");

    put32(text + SUSPEND_CALL, A64_MOV_W0_WZR);
    put32(text + RESUME_CALL, A64_MOV_W0_WZR);

    out = open(argv[2], O_WRONLY | O_CREAT | O_EXCL, 0644);
    if (out < 0) die("create output");
    if (write(out, image, (size_t)st.st_size) != st.st_size || fsync(out) < 0)
        die("write output");
    if (close(out) < 0) die("close output");
    free(image);
    puts("patched exactly mdata->irq suspend/resume wake calls");
    return 0;
}
