// The Mac Toolbox shims (Carbon on Intel: File Manager, QuickDraw, ...): what
// they share. Toolbox structures have the same layout as on the PowerPC (mac68k
// alignment) but are little-endian, like everything in the guest window.
//
// A shim is `static void sh_Name(XLCPU *c)`: it reads arguments with A(i) and
// sets the result with RET(v) (or not at all for 0). Unlike the runtime's own
// shims, it does not pop the return address: shims registered with REGISTER are
// called through xl_find_mac_shim, which does that after they return, so they
// may call each other.
#ifndef MAC_H
#define MAC_H
#include "rt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef XLCPU PPC;   // shims shared with the PowerPC runtime keep their spelling

#define G(a) GP(a)
typedef uint64_t u64u __attribute__((aligned(1), may_alias));
typedef uint32_t u32u __attribute__((aligned(1), may_alias));
typedef uint16_t u16u __attribute__((aligned(1), may_alias));
typedef uint8_t u8u __attribute__((may_alias));
static inline uint32_t LD32(uint32_t a) { return *(const u32u *)G(a); }
static inline uint32_t LD16(uint32_t a) { return *(const u16u *)G(a); }
static inline uint32_t LD8(uint32_t a) { return *(const u8u *)G(a); }
static inline uint64_t LD64(uint32_t a) { return *(const u64u *)G(a); }
static inline void ST32(uint32_t a, uint32_t v) { *(u32u *)G(a) = v; }
static inline void ST16(uint32_t a, uint32_t v) { *(u16u *)G(a) = (uint16_t)v; }
static inline void ST8(uint32_t a, uint32_t v) { *(u8u *)G(a) = (uint8_t)v; }
static inline void ST64(uint32_t a, uint64_t v) { *(u64u *)G(a) = v; }
// big-endian data (file contents, resources as stored)
static inline uint32_t BE32(const void *p) { return __builtin_bswap32(*(const u32u *)p); }
static inline uint32_t BE16(const void *p) { return __builtin_bswap16(*(const u16u *)p); }

extern int xl_verbose;
#define ppc_log xl_log
#define ppc_verbose xl_verbose

typedef void (*Shim)(XLCPU *c);
#define A(i) xl_arg(c, i)
// an argument as an lvalue (to call another shim with other arguments)
#define AR(i) (*(uint32_t *)GP(c->r[ESP] + 4 + 4 * (i)))
// a double argument in words i and i + 1
static inline double FARG_(XLCPU *c, int i) { double d; uint32_t w[2] = {xl_arg(c, i), xl_arg(c, i + 1)}; memcpy(&d, w, 8); return d; }
#define FARG(i) FARG_(c, i)
#define RET(v) ((void)(c->r[EAX] = (uint32_t)(v)))
static inline void RET_OK(XLCPU *c) { c->r[EAX] = 0; }
static inline void RET_ERR(XLCPU *c, int e) { c->r[EAX] = (uint32_t)e; }
// a 64-bit result (edx:eax)
static inline void RET64(XLCPU *c, uint64_t v) { c->r[EAX] = (uint32_t)v; c->r[EDX] = (uint32_t)(v >> 32); }
// a floating point result (st(0))
static inline void FRET_(XLCPU *c, double v) { c->top = (c->top - 1) & 7; c->st[c->top] = v; }
#define FRET(v) FRET_(c, (double)(v))

typedef struct { const char *name; Shim fn; } ShimDef;
void mac_register(const ShimDef *d, int n);
#define REGISTER(T) __attribute__((constructor)) static void reg_##T(void) { mac_register(T, (int)(sizeof T / sizeof *T)); }
#define S(n) {"_" #n, sh_##n}
XLShim xl_find_mac_shim(const char *name);   // NULL, or a shim that pops the return address
int mac_is_shim(XLShim f);
Shim mac_shim(const char *name);             // the registered shim itself (to call from another)
uint32_t mac_shim_call(const char *name, int n, const uint32_t *args);   // with guest arguments
#define SHIM_CALL(name, ...) mac_shim_call(name, (int)(sizeof((uint32_t[]){__VA_ARGS__}) / 4), (uint32_t[]){__VA_ARGS__})

// calls into guest code (function addresses; the PowerPC's transition vectors)
static inline uint32_t ppc_callback(uint32_t f, int n, const uint32_t *a) { return xl_guest_call(f, n, a); }
static inline uint32_t ppc_cb0(uint32_t f) { return xl_guest_call(f, 0, NULL); }
static inline uint32_t ppc_cb1(uint32_t f, uint32_t a) { uint32_t v[] = {a}; return xl_guest_call(f, 1, v); }
static inline uint32_t ppc_cb2(uint32_t f, uint32_t a, uint32_t b) { uint32_t v[] = {a, b}; return xl_guest_call(f, 2, v); }
static inline uint32_t ppc_cb3(uint32_t f, uint32_t a, uint32_t b, uint32_t c) { uint32_t v[] = {a, b, c}; return xl_guest_call(f, 3, v); }
static inline uint32_t ppc_cb4(uint32_t f, uint32_t a, uint32_t b, uint32_t c, uint32_t d) { uint32_t v[] = {a, b, c, d}; return xl_guest_call(f, 4, v); }
static inline uint32_t ppc_cb5(uint32_t f, uint32_t a, uint32_t b, uint32_t c, uint32_t d, uint32_t e) { uint32_t v[] = {a, b, c, d, e}; return xl_guest_call(f, 5, v); }
// a host procedure the guest can call (a UPP, an event handler)
uint32_t ppc_host_tvec(Shim fn);

// guest heap
#define gmalloc xl_malloc
#define gcalloc xl_calloc
#define gfree xl_free
#define grealloc xl_realloc
#define gsize xl_msize
#define gstrdup xl_strdup
// handles: a guest block {data, size} (as the runtime's NewHandle makes)
uint32_t NewHandleG(uint32_t n);
uint32_t NewHandleClearG(uint32_t n);
uint32_t NewHandleFrom(const void *p, uint32_t n);
void DisposeHandleG(uint32_t h);
uint32_t HSize(uint32_t h);
int HSetSize(uint32_t h, uint32_t n);
static inline uint32_t HP(uint32_t h) { return h ? LD32(h) : 0; }
int is_handle(uint32_t h);
extern int16_t mem_err;

// guest strings
void p2c(uint32_t pstr, char *out, size_t n);
void c2p(const char *s, uint32_t pstr);
#ifdef __OBJC__
#import <Foundation/Foundation.h>
NSString *pstr_ns(uint32_t pstr);
NSString *mac_ns(const void *bytes, size_t n);
void ns_pstr(NSString *s, uint32_t pstr);
#endif

// guest-visible tokens for host objects (WindowRef, ControlRef, ...)
uint32_t tok_new(void *obj, uint32_t size, uint32_t tag);
void *tok_get(uint32_t t, uint32_t tag);
void tok_free(uint32_t t);

// QuickDraw rectangles and points (top, left, bottom, right; v, h)
typedef struct { int16_t top, left, bottom, right; } QRect;
typedef struct { int16_t v, h; } QPoint;
static inline QRect RECT(uint32_t a)
{
	QRect r = {(int16_t)LD16(a), (int16_t)LD16(a + 2), (int16_t)LD16(a + 4), (int16_t)LD16(a + 6)};
	return r;
}
static inline void PUTRECT(uint32_t a, QRect r) { ST16(a, r.top); ST16(a + 2, r.left); ST16(a + 4, r.bottom); ST16(a + 6, r.right); }
// a Point passed by value: its 4 bytes as one stack word, v first in memory
static inline QPoint PT(uint32_t v) { QPoint p = {(int16_t)v, (int16_t)(v >> 16)}; return p; }
static inline uint32_t PTV(QPoint p) { return ((uint32_t)(uint16_t)p.h << 16) | (uint16_t)p.v; }
static inline QPoint LDPT(uint32_t a) { QPoint p = {(int16_t)LD16(a), (int16_t)LD16(a + 2)}; return p; }
static inline void STPT(uint32_t a, QPoint p) { ST16(a, p.v); ST16(a + 2, p.h); }

#define FOURCC(a) ((uint32_t)(a))

// the application
extern char ppc_app_path[1024];   // the bundle
extern char ppc_app_dir[1024];    // the folder holding it
void mac_init(void);

#endif
