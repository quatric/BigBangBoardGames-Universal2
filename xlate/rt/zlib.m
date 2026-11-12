// zlib for translated code: the guest's z_stream is the 32-bit layout (56
// bytes), the host's is 112. Each guest stream gets a host stream (kept by the
// guest stream's address); its buffers are guest memory, which the host reads
// and writes in place. The guest's zalloc/zfree are not used.
#include <zlib.h>
#include "rt.h"

typedef struct {
	uint32_t next_in, avail_in, total_in;
	uint32_t next_out, avail_out, total_out;
	uint32_t msg, state, zalloc, zfree, opaque;
	int32_t data_type;
	uint32_t adler, reserved;
} GZ;

static XLMap streams_, *streams = &streams_;   // guest z_stream -> host z_stream *

static z_stream *host_of(uint32_t g) { return (z_stream *)(uintptr_t)xl_map_get(streams, g); }

static void in(GZ *g, z_stream *h)
{
	h->next_in = g->next_in ? (Bytef *)GP(g->next_in) : Z_NULL;
	h->avail_in = g->avail_in;
	h->next_out = g->next_out ? (Bytef *)GP(g->next_out) : Z_NULL;
	h->avail_out = g->avail_out;
}

static void out(GZ *g, z_stream *h)
{
	g->next_in = h->next_in ? g->next_in + (uint32_t)(h->next_in - (Bytef *)GP(g->next_in)) : 0;
	g->avail_in = h->avail_in;
	g->next_out = h->next_out ? g->next_out + (uint32_t)(h->next_out - (Bytef *)GP(g->next_out)) : 0;
	g->avail_out = h->avail_out;
	g->total_in = (uint32_t)h->total_in;
	g->total_out = (uint32_t)h->total_out;
	g->data_type = h->data_type;
	g->adler = (uint32_t)h->adler;
	static uint32_t msg;
	if (h->msg) {
		xl_free(msg);
		msg = xl_strdup(h->msg);
	}
	g->msg = h->msg ? msg : 0;
}

// a new host stream for the guest's, or NULL
static z_stream *open_stream(uint32_t ga)
{
	z_stream *h = host_of(ga);
	if (!h) {
		h = calloc(1, sizeof *h);
		xl_map_put(streams, ga, (uint64_t)(uintptr_t)h);
	}
	memset(h, 0, sizeof *h);
	GZ *g = GP(ga);
	in(g, h);
	return h;
}

static void close_stream(uint32_t ga)
{
	z_stream *h = host_of(ga);
	if (h) {
		xl_map_del(streams, ga);
		free(h);
	}
	((GZ *)GP(ga))->state = 0;
}

static void opened(XLCPU *c, uint32_t ga, z_stream *h, int r)
{
	GZ *g = GP(ga);
	out(g, h);
	if (r == Z_OK)
		g->state = ga;   // non-null while open (some code tests it)
	else
		close_stream(ga);
	xl_ret(c, (uint32_t)r);
}

static void sh_inflateInit_(XLCPU *c)
{
	uint32_t ga = xl_arg(c, 0);
	z_stream *h = open_stream(ga);
	opened(c, ga, h, inflateInit(h));
}

static void sh_inflateInit2_(XLCPU *c)
{
	uint32_t ga = xl_arg(c, 0);
	z_stream *h = open_stream(ga);
	opened(c, ga, h, inflateInit2(h, (int)xl_arg(c, 1)));
}

static void sh_deflateInit_(XLCPU *c)
{
	uint32_t ga = xl_arg(c, 0);
	z_stream *h = open_stream(ga);
	opened(c, ga, h, deflateInit(h, (int)xl_arg(c, 1)));
}

static void sh_deflateInit2_(XLCPU *c)
{
	uint32_t ga = xl_arg(c, 0);
	z_stream *h = open_stream(ga);
	opened(c, ga, h, deflateInit2(h, (int)xl_arg(c, 1), (int)xl_arg(c, 2), (int)xl_arg(c, 3), (int)xl_arg(c, 4), (int)xl_arg(c, 5)));
}

// a call on an open stream: f(h, arg 1)
static void step(XLCPU *c, int (*f)(z_stream *, int), int end)
{
	uint32_t ga = xl_arg(c, 0);
	z_stream *h = host_of(ga);
	if (!h) {
		xl_ret(c, (uint32_t)Z_STREAM_ERROR);
		return;
	}
	GZ *g = GP(ga);
	in(g, h);
	int r = f(h, (int)xl_arg(c, 1));
	out(g, h);
	if (end)
		close_stream(ga);
	xl_ret(c, (uint32_t)r);
}

static int f_inflate(z_stream *h, int a) { return inflate(h, a); }
static int f_deflate(z_stream *h, int a) { return deflate(h, a); }
static int f_inflateEnd(z_stream *h, int a) { (void)a; return inflateEnd(h); }
static int f_deflateEnd(z_stream *h, int a) { (void)a; return deflateEnd(h); }
static int f_inflateReset(z_stream *h, int a) { (void)a; return inflateReset(h); }
static int f_deflateReset(z_stream *h, int a) { (void)a; return deflateReset(h); }

static void sh_inflate(XLCPU *c) { step(c, f_inflate, 0); }
static void sh_deflate(XLCPU *c) { step(c, f_deflate, 0); }
static void sh_inflateEnd(XLCPU *c) { step(c, f_inflateEnd, 1); }
static void sh_deflateEnd(XLCPU *c) { step(c, f_deflateEnd, 1); }
static void sh_inflateReset(XLCPU *c) { step(c, f_inflateReset, 0); }
static void sh_deflateReset(XLCPU *c) { step(c, f_deflateReset, 0); }

static void sh_crc32(XLCPU *c)
{
	uint32_t buf = xl_arg(c, 1);
	xl_ret(c, (uint32_t)crc32(xl_arg(c, 0), buf ? (const Bytef *)GP(buf) : Z_NULL, xl_arg(c, 2)));
}

static void sh_adler32(XLCPU *c)
{
	uint32_t buf = xl_arg(c, 1);
	xl_ret(c, (uint32_t)adler32(xl_arg(c, 0), buf ? (const Bytef *)GP(buf) : Z_NULL, xl_arg(c, 2)));
}

static void sh_compress(XLCPU *c)
{
	uLongf n = *(uint32_t *)GP(xl_arg(c, 1));
	int r = compress(GP(xl_arg(c, 0)), &n, GP(xl_arg(c, 2)), xl_arg(c, 3));
	*(uint32_t *)GP(xl_arg(c, 1)) = (uint32_t)n;
	xl_ret(c, (uint32_t)r);
}

static void sh_uncompress(XLCPU *c)
{
	uLongf n = *(uint32_t *)GP(xl_arg(c, 1));
	int r = uncompress(GP(xl_arg(c, 0)), &n, GP(xl_arg(c, 2)), xl_arg(c, 3));
	*(uint32_t *)GP(xl_arg(c, 1)) = (uint32_t)n;
	xl_ret(c, (uint32_t)r);
}

static const struct { const char *name; XLShim fn; } zlib_shims[] = {
	{"_inflateInit_", sh_inflateInit_},
	{"_inflateInit2_", sh_inflateInit2_},
	{"_deflateInit_", sh_deflateInit_},
	{"_deflateInit2_", sh_deflateInit2_},
	{"_inflate", sh_inflate},
	{"_deflate", sh_deflate},
	{"_inflateEnd", sh_inflateEnd},
	{"_deflateEnd", sh_deflateEnd},
	{"_inflateReset", sh_inflateReset},
	{"_deflateReset", sh_deflateReset},
	{"_crc32", sh_crc32},
	{"_adler32", sh_adler32},
	{"_compress", sh_compress},
	{"_uncompress", sh_uncompress},
	{0}
};

XLShim xl_find_zlib_shim(const char *name)
{
	for (int i = 0; zlib_shims[i].name; i++)
		if (!strcmp(zlib_shims[i].name, name))
			return zlib_shims[i].fn;
	return NULL;
}
