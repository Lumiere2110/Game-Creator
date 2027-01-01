#include <stdio.h>
#include "gc_io.h"

int main(void) {
    int w = gc_read_int();
    // 高さ h も読もう

    printf("CELLS: %d\n", w);
    return 0;
}
