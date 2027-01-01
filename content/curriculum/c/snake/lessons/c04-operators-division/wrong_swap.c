#include <stdio.h>

int main(void) {
    int w = 5;
    int idx = 13;
    printf("POS: (%d, %d)\n", idx / w, idx % w);
    printf("PROGRESS: %.1f\n", (double)(idx + 1) * 100.0 / 20);
    return 0;
}
