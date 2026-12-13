/*
 * Minimal POSIX regex.h compatibility surface for the UVM 1.2 DPI sources.
 * The implementation is provided by regex_compat.cpp using std::regex.
 */
#ifndef BMS_UVM_REGEX_COMPAT_H
#define BMS_UVM_REGEX_COMPAT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    void *implementation;
    int compile_flags;
} regex_t;

typedef struct {
    size_t rm_so;
    size_t rm_eo;
} regmatch_t;

#define REG_EXTENDED  0x01
#define REG_ICASE     0x02
#define REG_NOSUB     0x04
#define REG_NEWLINE   0x08

#define REG_NOTBOL    0x01
#define REG_NOTEOL    0x02

#define REG_NOMATCH   1
#define REG_BADPAT    2
#define REG_ESPACE    3

int regcomp(regex_t *preg, const char *pattern, int cflags);
int regexec(const regex_t *preg, const char *string, size_t nmatch,
            regmatch_t pmatch[], int eflags);
size_t regerror(int errcode, const regex_t *preg, char *errbuf, size_t errbuf_size);
void regfree(regex_t *preg);

#ifdef __cplusplus
}
#endif

#endif /* BMS_UVM_REGEX_COMPAT_H */
