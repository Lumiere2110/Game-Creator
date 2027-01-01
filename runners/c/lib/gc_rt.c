/* プレイヤーのプログラムと一緒にリンクする、見張り用の小さなライブラリ。
 *
 * - UBSan（-fsanitize=undefined）が見つけた未定義動作を、種類と行つきで外側に知らせて止める。
 * - malloc・free を見張り、二重解放・解放後の使用・範囲外・解放忘れを見つける。
 *   malloc で渡した場所の状態を「影」に記録し（8 バイトごとに 1 バイト）、main.c の読み書きのたびに確かめる。
 * 外側への知らせは "gc" という口から出す。標準出力とは混ざらない。
 */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define GC(name) __attribute__((import_module("gc"), import_name(#name)))
GC(report) void __gc_report(const char *kind, size_t size, uint32_t line, uint32_t column);
GC(leak) void __gc_leak(size_t blocks, size_t bytes);

struct place { const char *file; uint32_t line, column; };

static _Noreturn void stop(const char *kind, const struct place *at) {
    __gc_report(kind, strlen(kind), at ? at->line : 0, at ? at->column : 0);
    __builtin_trap(); /* 標準出力に残った文字は、外側が __gc_flush で書き出す */
}

__attribute__((export_name("__gc_flush"))) void __gc_flush(void) { fflush(stdout); }

/* ---- UBSan の呼び出し先 ---- */

struct type { uint16_t kind, info; char name[]; };
struct with_type { struct place at; const struct type *type; };

static int is_zero(const struct type *type, uintptr_t value) {
    if (type->kind == 0 && (1u << (type->info >> 1)) > 32) { /* 64 ビットの値は、番地で渡される */
        static const char zero[16];
        return memcmp((const void *)value, zero, (1u << (type->info >> 1)) / 8) == 0;
    }
    return value == 0;
}

#define UB3(name, kind) _Noreturn void __ubsan_handle_##name##_abort(struct place *at, uintptr_t a, uintptr_t b) { (void)a; (void)b; stop(kind, at); }
#define UB2(name, kind) _Noreturn void __ubsan_handle_##name##_abort(struct place *at, uintptr_t a) { (void)a; stop(kind, at); }
#define UB1(name, kind) _Noreturn void __ubsan_handle_##name(struct place *at) { stop(kind, at); }
UB3(add_overflow, "overflow")
UB3(sub_overflow, "overflow")
UB3(mul_overflow, "overflow")
UB3(shift_out_of_bounds, "shift")
UB3(pointer_overflow, "pointer")
UB2(negate_overflow, "overflow")
UB2(out_of_bounds, "bounds")
UB2(vla_bound_not_positive, "array_size")
UB2(load_invalid_value, "invalid_value")
UB2(function_type_mismatch, "function")
UB2(nonnull_return_v1, "null")
UB1(nonnull_arg_abort, "null")
UB1(invalid_builtin_abort, "builtin")
UB1(builtin_unreachable, "unreachable")
UB1(missing_return, "missing_return")

_Noreturn void __ubsan_handle_divrem_overflow_abort(struct with_type *data, uintptr_t left, uintptr_t right) {
    (void)left;
    stop(is_zero(data->type, right) ? "divide" : "overflow", &data->at);
}

_Noreturn void __ubsan_handle_type_mismatch_v1_abort(struct place *at, uintptr_t pointer) {
    stop(pointer ? "bounds" : "null", at);
}

/* ---- 確保の見張り ---- */

enum { GAP = 16, LIMIT = 64 << 20, KEEP = 8 << 20 };
/* 影の値：0 は見張らない場所、1〜7 は先頭からそのバイト数だけ使える、それ以外は使えない */
enum { HEAD = 0xF1, HEAD_FREED = 0xF2, HEAD_END = 0xF3, EDGE = 0xFA, FREED = 0xFD }; /* HEAD は見出しの前半だけ。8 バイトずれた番地と見分ける */
struct block { size_t size; struct block *next; size_t zero[2]; }; /* 16 バイト */
_Static_assert(sizeof(struct block) == GAP, "block");

static uint8_t shadow[LIMIT / 8];
static size_t live_blocks, live_bytes, kept_bytes;
static struct block *oldest, *newest;

void *__real_malloc(size_t);
void __real_free(void *);

static size_t round8(size_t size) { return (size + 7) & ~(size_t)7; }
static void mark(uintptr_t start, size_t size, uint8_t value) { memset(shadow + start / 8, value, size / 8); }

static void at_end(void) {
    if (live_blocks) __gc_leak(live_blocks, live_bytes);
}
__attribute__((constructor(101))) static void begin(void) { atexit(at_end); } /* 最初に登録するので、最後に呼ばれる */

void *__wrap_malloc(size_t size) {
    if (size > LIMIT) return NULL;
    size_t inside = round8(size);
    struct block *block = __real_malloc(GAP + inside + GAP);
    if (!block) return NULL;
    block->size = size;
    block->next = NULL;
    uintptr_t start = (uintptr_t)(block + 1);
    mark((uintptr_t)block, GAP / 2, HEAD);
    mark((uintptr_t)block + GAP / 2, GAP / 2, HEAD_END);
    mark(start, inside, 0);
    if (size % 8) shadow[(start + size) / 8] = (uint8_t)(size % 8);
    mark(start + inside, GAP, EDGE);
    memset((void *)start, 0xCD, size);
    memset((char *)start + size, 0xFA, inside - size + GAP);
    live_blocks++;
    live_bytes += size;
    return (void *)start;
}

static struct block *find(void *pointer) {
    uintptr_t start = (uintptr_t)pointer;
    if (start % 8 || start < GAP || start >= LIMIT) stop("bad_free", 0);
    struct block *block = (struct block *)pointer - 1;
    uint8_t state = shadow[(uintptr_t)block / 8];
    if (state == HEAD_FREED) stop("double_free", 0);
    if (state != HEAD) stop("bad_free", 0);
    return block;
}

void __wrap_free(void *pointer) {
    if (!pointer) return;
    struct block *block = find(pointer);
    size_t inside = round8(block->size);
    const uint8_t *edge = (uint8_t *)pointer + block->size;
    for (size_t i = 0; i < inside - block->size + GAP; i++) /* 標準ライブラリの中での書きすぎは、ここで見つかる */
        if (edge[i] != 0xFA) stop("heap_overflow", 0);
    memset(pointer, 0xDD, block->size);
    mark((uintptr_t)block, GAP / 2, HEAD_FREED);
    mark((uintptr_t)pointer, inside + GAP, FREED);
    live_blocks--;
    live_bytes -= block->size;
    /* すぐには使い回さず、しばらく取っておく（解放後の使用を見つけるため） */
    if (newest) newest->next = block; else oldest = block;
    newest = block;
    kept_bytes += GAP + inside + GAP;
    while (kept_bytes > KEEP) {
        struct block *old = oldest;
        kept_bytes -= GAP + round8(old->size) + GAP;
        oldest = old->next;
        if (!oldest) newest = NULL;
        __real_free(old);
    }
}

void *__wrap_calloc(size_t count, size_t size) {
    if (size && count > LIMIT / size) return NULL;
    void *pointer = __wrap_malloc(count * size);
    if (pointer) memset(pointer, 0, count * size);
    return pointer;
}

void *__wrap_realloc(void *pointer, size_t size) {
    if (!pointer) return __wrap_malloc(size);
    size_t old = find(pointer)->size;
    void *fresh = __wrap_malloc(size);
    if (!fresh) return NULL;
    memcpy(fresh, pointer, old < size ? old : size);
    __wrap_free(pointer);
    return fresh;
}

/* main.c の読み書きのたびに、コンパイラが差し込んだ呼び出しがここに来る */
static void check(uintptr_t start, size_t size) {
    if (start >= LIMIT) return; /* メモリの外。この後の読み書きで止まる */
    uint8_t state = shadow[start / 8];
    if (!state || (state < 8 && start % 8 + size <= state)) return;
    stop(state == FREED || state == HEAD_FREED ? "use_after_free" : "bounds", 0);
}
#define WATCH(size) \
    void __sanitizer_cov_load##size(void *at) { check((uintptr_t)at, size); } \
    void __sanitizer_cov_store##size(void *at) { check((uintptr_t)at, size); }
WATCH(1)
WATCH(2)
WATCH(4)
WATCH(8)
WATCH(16)
