#include <stdio.h>
#include "gc_io.h"

int main(void) {
    int w = gc_read_int();
    // ok1、h、ok2 を作ろう

    printf("w=%d\n", w);
    return 0;
}
