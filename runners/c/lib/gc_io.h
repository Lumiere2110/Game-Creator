/* 05〜09 課などで使う、整数を1行ずつ安全に読む関数。配列やポインタを学ぶ前でも使えるように用意した。
 * 中身（fgets と strtol）は 10 課と 15 課で自分で書く。標準のヘッダーではなく、このゲームだけのもの。
 * ヘッダーだけで完結させ、#include したときだけ名前ができるようにしてある。 */
#ifndef GC_IO_H
#define GC_IO_H
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int gc_io_ok_ = 0;

/* 1行読んで整数にする。空行・数ではない文字・余分な文字・int に入らない数なら 0 を返す。 */
static inline int gc_read_int(void) {
    char line[64];
    gc_io_ok_ = 0;
    if (!fgets(line, sizeof line, stdin)) return 0;
    if (!strchr(line, '\n')) { /* 長すぎる行は、次の行とまざらないように最後まで読む */
        int extra = 0;
        for (int c = getchar(); c != EOF && c != '\n'; c = getchar()) extra = 1;
        if (extra) return 0;
    }
    char *end = line;
    errno = 0;
    long value = strtol(line, &end, 10);
    if (end == line || errno != 0 || value < INT_MIN || value > INT_MAX) return 0;
    while (isspace((unsigned char)*end)) end++;
    if (*end != '\0') return 0;
    gc_io_ok_ = 1;
    return (int)value;
}

/* 直前の gc_read_int() が正しく読めていれば 1、だめなら 0。 */
static inline int gc_input_ok(void) { return gc_io_ok_; }
#endif
