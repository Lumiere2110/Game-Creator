#include <stdio.h>
#include "gc_io.h"

int main(void) {
    int w = gc_read_int();
    int h = gc_read_int();
    int ok1 = gc_input_ok();
    int ok2 = gc_input_ok();
    printf("w=%d ok1=%d\n", w, ok1);
    printf("h=%d ok2=%d\n", h, ok2);
    printf("area=%d\n", w * h);
    return 0;
}
