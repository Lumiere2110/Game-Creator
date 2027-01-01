/* 採点のときだけリンクする入口。プレイヤーの main は別名にしてあり、ここから gc_test()（教材の採点側）を呼ぶ。 */
#include <stdarg.h>
#include <stdio.h>
#include "gc_test.h"

__attribute__((import_module("gc"), import_name("result"))) void __gc_result(const char *text, size_t size);
__attribute__((import_module("gc"), import_name("done"))) void __gc_done(void);

void gc_result(const char *format, ...) {
    char text[1024];
    va_list values;
    va_start(values, format);
    int size = vsnprintf(text, sizeof text, format, values);
    va_end(values);
    if (size > 0) __gc_result(text, (size_t)size < sizeof text ? (size_t)size : sizeof text - 1);
}

int main(void) {
    gc_test();
    __gc_done(); /* ここまで来なければ、途中で終わったと分かる */
    return 0;
}
