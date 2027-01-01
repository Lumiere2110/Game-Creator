#include <stdio.h>
#include "gc_io.h"

int main(void) {
    int w = gc_read_int();
    int h = gc_read_int();
    printf("w=%d ok1=%d\n", w, 1);
    printf("h=%d ok2=%d\n", h, 1);
    printf("area=%d\n", w * h);
    return 0;
}
