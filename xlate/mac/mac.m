// What the Toolbox shims share (mac.h): their registry, handles, strings,
// tokens for host objects and host procedures the guest calls.
#import <Foundation/Foundation.h>
#include "mac.h"
#include <os/lock.h>

// ---- the registry -------------------------------------------------------------

typedef struct { const char *name; Shim fn; } Entry;
static Entry *shims;
static size_t nshims, capshims;

void mac_register(const ShimDef *d, int n)
{
	for (int i = 0; i < n; i++) {
		if (nshims == capshims) {
			capshims = capshims ? capshims * 2 : 512;
			shims = realloc(shims, capshims * sizeof *shims);
		}
		const char *n = d[i].name;
		if (n[0] != '_') {   // a table entry spelled without the C prefix
			char *u = malloc(strlen(n) + 2);
			u[0] = '_';
			strcpy(u + 1, n);
			n = u;
		}
		shims[nshims++] = (Entry){n, d[i].fn};
	}
}

Shim mac_shim(const char *name)
{
	char u[256];
	if (name[0] != '_') {   // a Toolbox name as the shims call it
		snprintf(u, sizeof u, "_%s", name);
		name = u;
	}
	for (size_t i = 0; i < nshims; i++)
		if (!strcmp(shims[i].name, name))
			return shims[i].fn;
	return NULL;
}

// The runtime calls a shim with the return address on the guest stack and the
// shim pops it. A Toolbox shim does not: each gets a small host trampoline
// (closures would do; there are only a few hundred, made once each).
#define MAXT 2048
static Shim tramp_fn[MAXT];
static int ntramp;
static os_unfair_lock tramp_lock = OS_UNFAIR_LOCK_INIT;

#include "tramps.h"

static XLShim tramp_for(Shim f)
{
	os_unfair_lock_lock(&tramp_lock);
	for (int i = 0; i < ntramp; i++)
		if (tramp_fn[i] == f) {
			os_unfair_lock_unlock(&tramp_lock);
			return tramps[i];
		}
	if (ntramp == MAXT)
		xl_die("too many Toolbox shims");
	int i = ntramp++;
	tramp_fn[i] = f;
	os_unfair_lock_unlock(&tramp_lock);
	return tramps[i];
}

// Core Foundation is the host's (through the runtime), but for the calls that
// take Toolbox structures
static int host_cf(const char *name)
{
	static const char *const toolbox[] = {"_CFBundleOpenBundleResourceMap", "_CFBundleCloseBundleResourceMap",
		"_CFURLCreateFromFSRef", "_CFURLGetFSRef", NULL};
	if (strncmp(name, "_CF", 3) && strncmp(name, "___CF", 5))
		return 0;
	for (int i = 0; toolbox[i]; i++)
		if (!strcmp(name, toolbox[i]))
			return 0;
	return 1;
}

static void sh_upp_new(XLCPU *c) { RET(A(0)); }       // a UPP is the procedure itself
static void sh_upp_dispose(XLCPU *c) { (void)c; }

XLShim xl_find_mac_shim(const char *name)
{
	mac_init();
	if (host_cf(name))
		return NULL;
	Shim f = mac_shim(name);
	size_t n = strlen(name);
	if (!f && n > 7 && !strcmp(name + n - 3, "UPP")) {
		if (!strncmp(name, "_New", 4))
			f = sh_upp_new;
		else if (!strncmp(name, "_Dispose", 8))
			f = sh_upp_dispose;
	}
	return f ? tramp_for(f) : NULL;
}

// a shim called from another: its arguments in a frame below the caller's
uint32_t mac_shim_call(const char *name, int n, const uint32_t *args)
{
	Shim f = mac_shim(name);
	if (!f)
		xl_die("SHIM_CALL: no shim %s", name);
	XLCPU *c = xl_cpu();
	uint32_t save = c->r[ESP];
	uint32_t sp = ((save - 64 - 4 * (uint32_t)(n + 1)) & ~15u);
	*(uint32_t *)GP(sp) = 0;   // the return address
	for (int i = 0; i < n; i++)
		*(uint32_t *)GP(sp + 4 + 4 * i) = args[i];
	c->r[ESP] = sp;
	c->r[EAX] = 0;
	f(c);
	c->r[ESP] = save;
	return c->r[EAX];
}

// host procedures given to the guest: a made-up import name per procedure
uint32_t ppc_host_tvec(Shim fn)
{
	static NSMutableDictionary *names;
	@synchronized([NSObject class]) {
		if (!names)
			names = [NSMutableDictionary new];
		NSValue *k = [NSValue valueWithPointer:(const void *)fn];
		NSString *n = names[k];
		if (!n) {
			n = [NSString stringWithFormat:@"__xl_hostproc_%p", (void *)fn];
			names[k] = n;
			ShimDef d = {strdup(n.UTF8String), fn};
			mac_register(&d, 1);
		}
		return xl_thunk_for(n.UTF8String);
	}
}

// ---- handles ------------------------------------------------------------------

int16_t mem_err;
static XLMap handles;   // handle -> 1

uint32_t NewHandleG(uint32_t n)
{
	uint32_t h = xl_calloc(8);
	ST32(h, xl_malloc(n ? n : 1));
	ST32(h + 4, n);
	xl_map_put(&handles, h, 1);
	return h;
}

uint32_t NewHandleClearG(uint32_t n)
{
	uint32_t h = NewHandleG(n);
	memset(G(HP(h)), 0, n);
	return h;
}

uint32_t NewHandleFrom(const void *src, uint32_t n)
{
	uint32_t h = NewHandleG(n);
	if (n)
		memcpy(G(HP(h)), src, n);
	return h;
}

int is_handle(uint32_t h) { return h && xl_map_get(&handles, h); }

void DisposeHandleG(uint32_t h)
{
	if (!h)
		return;
	xl_map_del(&handles, h);
	xl_free(LD32(h));
	xl_free(h);
}

uint32_t HSize(uint32_t h) { return h ? LD32(h + 4) : 0; }

int HSetSize(uint32_t h, uint32_t n)
{
	if (!h)
		return -109;   // nilHandleErr
	uint32_t p = xl_realloc(LD32(h), n ? n : 1);
	if (!p)
		return -108;
	ST32(h, p);
	ST32(h + 4, n);
	return 0;
}

// ---- tokens -------------------------------------------------------------------

typedef struct { uint32_t addr, tag; void *obj; } Tok;
static Tok *toks;
static size_t ntoks, captoks;

uint32_t tok_new(void *obj, uint32_t size, uint32_t tag)
{
	uint32_t a = xl_calloc(size < 16 ? 16 : size);
	if (ntoks == captoks) {
		captoks = captoks ? captoks * 2 : 256;
		toks = realloc(toks, captoks * sizeof *toks);
	}
	size_t i = ntoks;
	while (i > 0 && toks[i - 1].addr > a) {
		toks[i] = toks[i - 1];
		i--;
	}
	toks[i] = (Tok){a, tag, obj};
	ntoks++;
	return a;
}

static Tok *tok_find(uint32_t t)
{
	size_t lo = 0, hi = ntoks;
	while (lo < hi) {
		size_t m = (lo + hi) / 2;
		if (toks[m].addr < t)
			lo = m + 1;
		else
			hi = m;
	}
	return lo < ntoks && toks[lo].addr == t ? &toks[lo] : NULL;
}

void *tok_get(uint32_t t, uint32_t tag)
{
	Tok *k = tok_find(t);
	return k && (!tag || k->tag == tag) ? k->obj : NULL;
}

void tok_free(uint32_t t)
{
	Tok *k = tok_find(t);
	if (!k)
		return;
	size_t i = k - toks;
	memmove(toks + i, toks + i + 1, (ntoks - i - 1) * sizeof *toks);
	ntoks--;
	xl_free(t);
}

// ---- strings ------------------------------------------------------------------

void p2c(uint32_t p, char *out, size_t n)
{
	size_t l = p ? LD8(p) : 0;
	if (l >= n)
		l = n - 1;
	if (l)
		memcpy(out, G(p + 1), l);
	out[l] = 0;
}

void c2p(const char *s, uint32_t p)
{
	size_t l = strlen(s);
	if (l > 255)
		l = 255;
	ST8(p, l);
	memcpy(G(p + 1), s, l);
}

NSString *mac_ns(const void *b, size_t n)
{
	NSString *s = [[NSString alloc] initWithBytes:b length:n encoding:NSMacOSRomanStringEncoding];
	return s ? [s autorelease] : @"";
}

NSString *pstr_ns(uint32_t p)
{
	if (!p)
		return @"";
	return mac_ns(G(p + 1), LD8(p));
}

void ns_pstr(NSString *s, uint32_t p)
{
	NSData *d = [s dataUsingEncoding:NSMacOSRomanStringEncoding allowLossyConversion:YES];
	size_t l = d.length > 255 ? 255 : d.length;
	ST8(p, l);
	memcpy(G(p + 1), d.bytes, l);
}

// ---- the application ----------------------------------------------------------

char ppc_app_path[1024], ppc_app_dir[1024];

void mem_set_resource_flag(uint32_t h, int on) { (void)h; (void)on; }

extern void fs_init(void);
extern void res_init(const char *app_rsrc);

void mac_init(void)
{
	static int done;
	if (done)
		return;
	done = 1;
	snprintf(ppc_app_path, sizeof ppc_app_path, "%s", [[NSBundle mainBundle] bundlePath].fileSystemRepresentation);
	snprintf(ppc_app_dir, sizeof ppc_app_dir, "%s", [[[NSBundle mainBundle] bundlePath] stringByDeletingLastPathComponent].fileSystemRepresentation);
	fs_init();
	NSBundle *b = [NSBundle mainBundle];
	NSString *r = [b.resourcePath stringByAppendingPathComponent:[b.executablePath.lastPathComponent stringByAppendingPathExtension:@"rsrc"]];
	res_init(r.fileSystemRepresentation);
}

void thread_idle(void) {}
