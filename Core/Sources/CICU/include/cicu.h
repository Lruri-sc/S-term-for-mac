// 系统自带 libicucore 的声明。SDK 里只有链接桩没有头文件，这里只声明用到的几个函数；
// 断行、断词、字符属性都走它，和 Chromium 用的是同一套 ICU 规则。
#ifndef CICU_H
#define CICU_H

#include <stdint.h>

typedef struct UBreakIterator UBreakIterator;

enum { UBRK_CHARACTER = 0, UBRK_WORD = 1, UBRK_LINE = 2, UBRK_SENTENCE = 3 };
enum { UBRK_DONE = -1 };
enum { UBRK_WORD_NONE = 0, UBRK_WORD_NONE_LIMIT = 100 };

// type 对应上面的 UBRK_*；status 传入前必须是 0，返回值 > 0 表示失败
UBreakIterator *ubrk_open(int32_t type, const char *locale, const uint16_t *text, int32_t textLength, int32_t *status);
void ubrk_close(UBreakIterator *bi);
void ubrk_setText(UBreakIterator *bi, const uint16_t *text, int32_t textLength, int32_t *status);
int32_t ubrk_current(const UBreakIterator *bi);
int32_t ubrk_first(UBreakIterator *bi);
int32_t ubrk_last(UBreakIterator *bi);
int32_t ubrk_next(UBreakIterator *bi);
int32_t ubrk_previous(UBreakIterator *bi);
int32_t ubrk_preceding(UBreakIterator *bi, int32_t offset);
int32_t ubrk_following(UBreakIterator *bi, int32_t offset);
int8_t ubrk_isBoundary(UBreakIterator *bi, int32_t offset);
int32_t ubrk_getRuleStatus(UBreakIterator *bi);

// UProperty / UCharCategory 的取值见 ICU 的 uchar.h
int32_t u_getIntPropertyValue(int32_t c, int32_t which);
int8_t u_hasBinaryProperty(int32_t c, int32_t which);
int8_t u_charType(int32_t c);
int32_t u_foldCase(int32_t c, uint32_t options);
int32_t u_toupper(int32_t c);
int32_t u_tolower(int32_t c);
int32_t uscript_getScript(int32_t c, int32_t *status);
int8_t uscript_hasScript(int32_t c, int32_t script);
int32_t uscript_getScriptExtensions(int32_t c, int32_t *scripts, int32_t capacity, int32_t *status);
const char *uscript_getShortName(int32_t script);
int32_t ublock_getCode(int32_t c);
uint8_t u_getCombiningClass(int32_t c);
int32_t u_charDirection(int32_t c);
int32_t u_charMirror(int32_t c);
int32_t u_getBidiPairedBracket(int32_t c);

// 规范化。返回的对象是全局的，不用释放
typedef struct UNormalizer2 UNormalizer2;
const UNormalizer2 *unorm2_getNFCInstance(int32_t *status);
const UNormalizer2 *unorm2_getNFKCInstance(int32_t *status);
int32_t unorm2_getRawDecomposition(const UNormalizer2 *normalizer, int32_t c, uint16_t *decomposition, int32_t capacity, int32_t *status);
int32_t unorm2_composePair(const UNormalizer2 *normalizer, int32_t a, int32_t b);

// 双向文字分段。para 传 0 = 段落方向从左到右；level 的最低位是方向（1 = 从右到左）
typedef struct UBiDi UBiDi;
UBiDi *ubidi_open(void);
void ubidi_close(UBiDi *bidi);
void ubidi_setPara(UBiDi *bidi, const uint16_t *text, int32_t length, uint8_t para, uint8_t *embeddingLevels, int32_t *status);
int32_t ubidi_getDirection(const UBiDi *bidi);
void ubidi_getLogicalRun(const UBiDi *bidi, int32_t start, int32_t *limit, uint8_t *level);
void ubidi_reorderVisual(const uint8_t *levels, int32_t length, int32_t *indexMap);

// 国际化域名（UTS #46）。options、errors 的取值见 ICU 的 uidna.h；info.size 要先填好
typedef struct UIDNA UIDNA;
typedef struct UIDNAInfo {
    int16_t size;
    int8_t isTransitionalDifferent;
    int8_t reservedB3;
    uint32_t errors;
    int32_t reservedI2;
    int32_t reservedI3;
} UIDNAInfo;
UIDNA *uidna_openUTS46(uint32_t options, int32_t *status);
int32_t uidna_nameToASCII(const UIDNA *idna, const uint16_t *name, int32_t length, uint16_t *output, int32_t capacity, UIDNAInfo *info, int32_t *status);

#endif
