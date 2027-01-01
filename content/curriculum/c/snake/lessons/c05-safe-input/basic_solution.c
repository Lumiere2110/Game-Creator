#include <stdio.h>
#include "gc_io.h"

int main(void) {
    int w = gc_read_int();
    int h = gc_read_int();
    printf("CELLS: %d\n", w * h);
    return 0;
}
