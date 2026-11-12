// Toolbox calls the Big Bang games make that the shared shims lack.
#import <Foundation/Foundation.h>
#include "mac.h"

static void sh_EnterMovies(PPC *c) { RET(0); }
static void sh_ExitMovies(PPC *c) { (void)c; }

// GetTime(DateTimeRec *): now, local time
static void sh_GetTime(PPC *c)
{
	time_t t = time(NULL);
	struct tm g;
	localtime_r(&t, &g);
	uint32_t d = A(0);
	ST16(d, g.tm_year + 1900);
	ST16(d + 2, g.tm_mon + 1);
	ST16(d + 4, g.tm_mday);
	ST16(d + 6, g.tm_hour);
	ST16(d + 8, g.tm_min);
	ST16(d + 10, g.tm_sec);
	ST16(d + 12, g.tm_wday + 1);
}

// SPBGetIndexedDevice(count, Str255 deviceName, Handle *deviceIconHandle): one
// sound input device, the built-in one
static void sh_SPBGetIndexedDevice(PPC *c)
{
	if ((int16_t)A(0) != 1) {
		RET(-221);   // siBadSoundInDevice
		return;
	}
	if (A(1))
		c2p("Built-in Input", A(1));
	if (A(2))
		ST32(A(2), 0);
	RET(0);
}

// URL Access (GameSmith's news and update checks): the Freeverse servers are
// gone, so every URL is one that cannot be opened
static void sh_URLNewReference(PPC *c)
{
	char u[256] = "";
	if (A(0))
		snprintf(u, sizeof u, "%s", (const char *)G(A(0)));
	if (ppc_verbose)
		ppc_log("URLNewReference %s: no network service", u);
	if (A(1))
		ST32(A(1), 0);
	RET(kURLInvalidURLError);
}
static void sh_URLOpen(PPC *c) { RET(kURLInvalidURLReferenceError); }
static void sh_URLIdle(PPC *c) { RET(0); }
static void sh_URLAbort(PPC *c) { RET(kURLInvalidURLReferenceError); }
static void sh_URLDisposeReference(PPC *c) { RET(A(0) ? 0 : kURLInvalidURLReferenceError); }

static const ShimDef bigbang_shims[] = {
	S(URLNewReference), S(URLOpen), S(URLIdle), S(URLAbort), S(URLDisposeReference),
	S(EnterMovies), S(ExitMovies), S(GetTime), S(SPBGetIndexedDevice),
};
REGISTER(bigbang_shims)
