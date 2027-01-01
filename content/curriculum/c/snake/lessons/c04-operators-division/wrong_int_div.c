#include <stdio.h>

int main(void) {
    int w = 5;
    int idx = 13;
    printf("POS: (%d, %d)\n", idx % w, idx / w);
    printf("PROGRESS: %.1f\n", (idx + 1) / 20 * 100.0);
    return 0;
}
