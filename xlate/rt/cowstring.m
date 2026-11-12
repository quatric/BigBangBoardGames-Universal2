// std::string and std::list of the GCC 4.0 libstdc++ (gone from macOS) that
// GameSmith and the games were built with, on guest memory.
//
// std::string is the reference-counted ("copy on write") one: the object is
// one pointer to the characters, which follow a _Rep header
//     length, capacity, refcount (-1 leaked, 0 one owner, n > 0 n+1 owners)
// Inline code in the guest reads and writes these fields itself (length(),
// operator[], the refcount in _M_dispose), so the layout is kept exactly.
// The empty string is the shared _Rep in _S_empty_rep_storage, whose address
// every image gets from data.m.
#import <Foundation/Foundation.h>
#include "rt.h"
#include <stdatomic.h>

#define A(i) xl_arg(c, i)
#define U32(a) (*(uint32_t *)GP(a))
#define I32(a) (*(int32_t *)GP(a))

enum { REP = 12 };    // header size: length, capacity, refcount

static uint32_t empty_rep(void)
{
	static uint32_t r;
	if (!r)
		r = xl_data_symbol("__ZNSs4_Rep20_S_empty_rep_storageE");
	return r;
}

static uint32_t rep_of(uint32_t chars) { return chars - REP; }
static uint32_t len_of(uint32_t rep) { return U32(rep); }
static uint32_t cap_of(uint32_t rep) { return U32(rep + 4); }
static int32_t ref_of(uint32_t rep) { return I32(rep + 8); }

// a new _Rep with room for cap characters, one owner, empty
static uint32_t rep_create(uint32_t cap)
{
	uint32_t r = xl_malloc(REP + cap + 1);
	U32(r) = 0;
	U32(r + 4) = cap;
	I32(r + 8) = 0;
	*(uint8_t *)GP(r + REP) = 0;
	return r;
}

static void rep_set_length(uint32_t r, uint32_t n)
{
	if (r == empty_rep())
		return;
	I32(r + 8) = 0;    // sharable
	U32(r) = n;
	*(uint8_t *)GP(r + REP + n) = 0;
}

static void rep_dispose(uint32_t r)
{
	if (r == empty_rep())
		return;
	if (atomic_fetch_add((_Atomic int32_t *)GP(r + 8), -1) <= 0)
		xl_free(r);
}

// the characters for a new owner: shared if the _Rep allows it, else copied
static uint32_t rep_grab(uint32_t r)
{
	if (r == empty_rep())
		return r + REP;
	if (ref_of(r) >= 0) {
		atomic_fetch_add((_Atomic int32_t *)GP(r + 8), 1);
		return r + REP;
	}
	uint32_t n = len_of(r);
	uint32_t nr = rep_create(n);
	memcpy(GP(nr + REP), GP(r + REP), n);
	rep_set_length(nr, n);
	return nr + REP;
}

static uint32_t from_bytes(const void *s, uint32_t n)
{
	if (!n)
		return empty_rep() + REP;
	uint32_t r = rep_create(n);
	memcpy(GP(r + REP), s, n);
	rep_set_length(r, n);
	return r + REP;
}

// basic_string(const char *, const allocator &)
static void sh_ctor_cstr(XLCPU *c)
{
	uint32_t self = A(0), s = A(1);
	if (!s)
		xl_die("std::string constructed from NULL");
	U32(self) = from_bytes(GP(s), (uint32_t)strlen((char *)GP(s)));
	xl_ret(c, self);
}

// basic_string(const char *, size_type, const allocator &)
static void sh_ctor_cstr_n(XLCPU *c)
{
	uint32_t self = A(0), s = A(1), n = A(2);
	U32(self) = from_bytes(GP(s), n);
	xl_ret(c, self);
}

// basic_string(const basic_string &)
static void sh_ctor_copy(XLCPU *c)
{
	uint32_t self = A(0), str = A(1);
	U32(self) = rep_grab(rep_of(U32(str)));
	xl_ret(c, self);
}

// basic_string(size_type, char, const allocator &)
static void sh_ctor_fill(XLCPU *c)
{
	uint32_t self = A(0), n = A(1), ch = A(2) & 0xff;
	if (!n) {
		U32(self) = empty_rep() + REP;
	} else {
		uint32_t r = rep_create(n);
		memset(GP(r + REP), (int)ch, n);
		rep_set_length(r, n);
		U32(self) = r + REP;
	}
	xl_ret(c, self);
}

// ~basic_string()
static void sh_dtor(XLCPU *c)
{
	rep_dispose(rep_of(U32(A(0))));
	xl_ret(c, 0);
}

// basic_string &assign(const basic_string &)
static void sh_assign_str(XLCPU *c)
{
	uint32_t self = A(0), str = A(1);
	if (U32(self) != U32(str)) {
		uint32_t p = rep_grab(rep_of(U32(str)));
		rep_dispose(rep_of(U32(self)));
		U32(self) = p;
	}
	xl_ret(c, self);
}

// basic_string &assign(const char *, size_type) (the source may lie inside this string)
static void sh_assign_cstr_n(XLCPU *c)
{
	uint32_t self = A(0), s = A(1), n = A(2);
	uint32_t p = from_bytes(GP(s), n);
	rep_dispose(rep_of(U32(self)));
	U32(self) = p;
	xl_ret(c, self);
}

// make room: replace len1 characters at pos by len2 uninitialized ones,
// unsharing the _Rep (basic_string::_M_mutate)
static void mutate(uint32_t self, uint32_t pos, uint32_t len1, uint32_t len2)
{
	uint32_t r = rep_of(U32(self));
	uint32_t old = len_of(r);
	uint32_t nsize = old + len2 - len1;
	uint32_t tail = old - pos - len1;
	if (nsize > cap_of(r) || ref_of(r) > 0 || r == empty_rep()) {
		uint32_t cap = nsize;
		if (cap > cap_of(r) && cap < 2 * cap_of(r))
			cap = 2 * cap_of(r);
		uint32_t nr = rep_create(cap);
		if (pos)
			memcpy(GP(nr + REP), GP(r + REP), pos);
		if (tail)
			memcpy(GP(nr + REP + pos + len2), GP(r + REP + pos + len1), tail);
		rep_dispose(r);
		U32(self) = nr + REP;
		r = nr;
	} else if (tail && len1 != len2) {
		memmove(GP(r + REP + pos + len2), GP(r + REP + pos + len1), tail);
	}
	rep_set_length(r, nsize);
}

static void sh_mutate(XLCPU *c)
{
	mutate(A(0), A(1), A(2), A(3));
	xl_ret(c, 0);
}

// basic_string &append(size_type, char)
static void sh_append_fill(XLCPU *c)
{
	uint32_t self = A(0), n = A(1), ch = A(2) & 0xff;
	if (n) {
		uint32_t len = len_of(rep_of(U32(self)));
		mutate(self, len, 0, n);
		memset(GP(U32(self) + len), (int)ch, n);
	}
	xl_ret(c, self);
}

// basic_string &append(const char *, size_type)
static void sh_append_cstr_n(XLCPU *c)
{
	uint32_t self = A(0), s = A(1), n = A(2);
	if (n) {
		uint8_t *tmp = malloc(n);   // the source may be inside this string
		memcpy(tmp, GP(s), n);
		uint32_t len = len_of(rep_of(U32(self)));
		mutate(self, len, 0, n);
		memcpy(GP(U32(self) + len), tmp, n);
		free(tmp);
	}
	xl_ret(c, self);
}

// basic_string &append(const basic_string &)
static void sh_append_str(XLCPU *c)
{
	uint32_t self = A(0), str = A(1);
	uint32_t n = len_of(rep_of(U32(str)));
	if (n) {
		uint8_t *tmp = malloc(n);
		memcpy(tmp, GP(U32(str)), n);
		uint32_t len = len_of(rep_of(U32(self)));
		mutate(self, len, 0, n);
		memcpy(GP(U32(self) + len), tmp, n);
		free(tmp);
	}
	xl_ret(c, self);
}

// void reserve(size_type)
static void sh_reserve(XLCPU *c)
{
	uint32_t self = A(0), n = A(1);
	uint32_t r = rep_of(U32(self));
	if (n > cap_of(r) || ref_of(r) > 0) {
		uint32_t len = len_of(r);
		uint32_t nr = rep_create(n > len ? n : len);
		memcpy(GP(nr + REP), GP(r + REP), len);
		rep_set_length(nr, len);
		rep_dispose(r);
		U32(self) = nr + REP;
	}
	xl_ret(c, 0);
}

// void _M_leak_hard(): the caller is about to hand out a reference into the
// characters, so they stop being shared
static void sh_leak_hard(XLCPU *c)
{
	uint32_t self = A(0);
	uint32_t r = rep_of(U32(self));
	if (r != empty_rep()) {
		if (ref_of(r) > 0)
			mutate(self, 0, 0, 0);
		I32(rep_of(U32(self)) + 8) = -1;
	}
	xl_ret(c, 0);
}

// void _Rep::_M_destroy(const allocator &)
static void sh_rep_destroy(XLCPU *c)
{
	uint32_t r = A(0);
	if (r != empty_rep())
		xl_free(r);
	xl_ret(c, 0);
}

// int __gnu_cxx::__exchange_and_add(volatile int *, int)
static void sh_exchange_and_add(XLCPU *c)
{
	xl_ret(c, (uint32_t)atomic_fetch_add((_Atomic int32_t *)GP(A(0)), (int32_t)A(1)));
}

// void __gnu_cxx::__atomic_add(volatile int *, int)
static void sh_atomic_add(XLCPU *c)
{
	atomic_fetch_add((_Atomic int32_t *)GP(A(0)), (int32_t)A(1));
	xl_ret(c, 0);
}

// std::_List_node_base { next, prev }
static void sh_list_hook(XLCPU *c)
{
	uint32_t self = A(0), pos = A(1);
	uint32_t prev = U32(pos + 4);
	U32(self) = pos;
	U32(self + 4) = prev;
	U32(prev) = self;
	U32(pos + 4) = self;
	xl_ret(c, 0);
}

static void sh_list_unhook(XLCPU *c)
{
	uint32_t self = A(0);
	uint32_t next = U32(self), prev = U32(self + 4);
	U32(prev) = next;
	U32(next + 4) = prev;
	xl_ret(c, 0);
}

static void sh_list_transfer(XLCPU *c)
{
	// this->transfer(first, last): move [first, last) before this
	uint32_t self = A(0), first = A(1), last = A(2);
	if (self != last) {
		uint32_t lp = U32(last + 4), fp = U32(first + 4), sp = U32(self + 4);
		U32(lp) = self;
		U32(fp) = last;
		U32(sp) = first;
		U32(self + 4) = lp;
		U32(last + 4) = fp;
		U32(first + 4) = sp;
	}
	xl_ret(c, 0);
}

static void sh_throw_out_of_range(XLCPU *c)
{
	xl_die("std::out_of_range: %s", A(0) ? (char *)GP(A(0)) : "");
}

static const struct { const char *name; XLShim fn; } cow_shims[] = {
	{"__ZNSsC1EPKcRKSaIcE", sh_ctor_cstr}, {"__ZNSsC2EPKcRKSaIcE", sh_ctor_cstr},
	{"__ZNSsC1EPKcmRKSaIcE", sh_ctor_cstr_n}, {"__ZNSsC2EPKcmRKSaIcE", sh_ctor_cstr_n},
	{"__ZNSsC1ERKSs", sh_ctor_copy}, {"__ZNSsC2ERKSs", sh_ctor_copy},
	{"__ZNSsC1EmcRKSaIcE", sh_ctor_fill}, {"__ZNSsC2EmcRKSaIcE", sh_ctor_fill},
	{"__ZNSsD1Ev", sh_dtor}, {"__ZNSsD2Ev", sh_dtor},
	{"__ZNSs6assignERKSs", sh_assign_str}, {"__ZNSsaSERKSs", sh_assign_str},
	{"__ZNSs6assignEPKcm", sh_assign_cstr_n},
	{"__ZNSs9_M_mutateEmmm", sh_mutate},
	{"__ZNSs6appendEmc", sh_append_fill},
	{"__ZNSs6appendEPKcm", sh_append_cstr_n},
	{"__ZNSs6appendERKSs", sh_append_str},
	{"__ZNSs7reserveEm", sh_reserve},
	{"__ZNSs12_M_leak_hardEv", sh_leak_hard},
	{"__ZNSs4_Rep10_M_destroyERKSaIcE", sh_rep_destroy},
	{"__ZN9__gnu_cxx18__exchange_and_addEPVii", sh_exchange_and_add},
	{"__ZN9__gnu_cxx12__atomic_addEPVii", sh_atomic_add},
	{"__ZNSt15_List_node_base4hookEPS_", sh_list_hook},
	{"__ZNSt15_List_node_base6unhookEv", sh_list_unhook},
	{"__ZNSt15_List_node_base8transferEPS_S0_", sh_list_transfer},
	{"__ZSt20__throw_out_of_rangePKc", sh_throw_out_of_range},
	{0}
};

XLShim xl_find_cowstring_shim(const char *name)
{
	for (int i = 0; cow_shims[i].name; i++)
		if (!strcmp(cow_shims[i].name, name))
			return cow_shims[i].fn;
	return NULL;
}
