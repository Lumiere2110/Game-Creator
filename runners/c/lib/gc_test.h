/* 教材の採点側（harness）が使う。正しい答えはここに書かず、プレイヤーの関数が返した値だけを gc_result で返す。 */
#ifndef GC_TEST_H
#define GC_TEST_H
void gc_test(void);
__attribute__((format(printf, 1, 2))) void gc_result(const char *format, ...);
#endif
