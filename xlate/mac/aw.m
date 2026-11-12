// Toolbox calls AppleWorks 6 needs beyond the World Book wizards': OS queues,
// QuickTime and Navigation Services availability, FSRef folder lookup, CFURL
// paths, volume parameters, the rest of MathLib and the C library.
#import <Foundation/Foundation.h>
#include "mac.h"
#include <math.h>

uint32_t cf_tok(CFTypeRef o);
CFTypeRef cf_obj(uint32_t t);
NSString *cf_string(uint32_t t);
const char *fsref_path(uint32_t ref, char *out, size_t n);
int fs_make_ref_for(const char *path, uint32_t ref);
void d_to_x80(double d, uint32_t a);
double x80_to_d(uint32_t a);
NSString *fs_folder_path(uint32_t type);
uint32_t res_get(uint32_t type, int16_t id, int one);

// ---- OS Utilities: queues (QHdr: flags 2, head 4, tail 4; elements link first)

static void sh_Enqueue(PPC *c)
{
	uint32_t e = A(0), q = A(1);
	ST32(e, 0);
	uint32_t tail = LD32(q + 6);
	if (tail)
		ST32(tail, e);
	else
		ST32(q + 2, e);
	ST32(q + 6, e);
}

static void sh_Dequeue(PPC *c)
{
	uint32_t e = A(0), q = A(1), prev = 0, p = LD32(q + 2);
	while (p && p != e) {
		prev = p;
		p = LD32(p);
	}
	if (!p) {
		RET(-1);   // qErr
		return;
	}
	uint32_t next = LD32(p);
	if (prev)
		ST32(prev, next);
	else
		ST32(q + 2, next);
	if (LD32(q + 6) == p)
		ST32(q + 6, prev);
	RET_OK(c);
}

// ---- Memory Manager: the guest heap is large; report room to spare

enum { ROOM = 256 << 20 };
static void sh_FreeMem(PPC *c) { RET(ROOM); }
static void sh_MaxMem(PPC *c)
{
	if (A(0))
		ST32(A(0), 0);   // grow
	RET(ROOM);
}
static void sh_PurgeSpace(PPC *c)
{
	ST32(A(0), ROOM);
	ST32(A(1), ROOM);
}
static void sh_CompactMem(PPC *c) { RET(ROOM); }
static void sh_PurgeMem(PPC *c) { (void)c; }
static void sh_ReserveMem(PPC *c) { (void)c; }
static void sh_StackSpace(PPC *c) { RET(c->r[ESP] - c->stack_lo); }
static void sh_TempFreeMem(PPC *c) { RET(ROOM); }
static void sh_TempMaxMem(PPC *c)
{
	if (A(0))
		ST32(A(0), ROOM);
	RET(ROOM);
}

// ---- availability

static void sh_NavServicesCanRun(PPC *c) { RET(1); }
static void sh_NavLibraryVersion(PPC *c) { RET(0x02008000); }
static void sh_FontToScript(PPC *c) { RET(0); }   // smRoman
static void sh_FontScript(PPC *c) { RET(0); }

// ---- files

// FSFindFolder(vRefNum, folderType, createFolder, FSRef *)

// PBHGetVolParmsSync(HParamBlockRec *): GetVolParmsInfoBuffer at ioBuffer
static void sh_PBHGetVolParmsSync(PPC *c)
{
	uint32_t pb = A(0), buf = LD32(pb + 32), n = LD32(pb + 36);
	uint8_t tmp[32] = {0};
	tmp[1] = 3;                                   // vMVersion
	uint32_t attr = (1u << 20) | (1u << 19) | (1u << 17) | (1u << 11);   // FSSpecs, long names, ...
	tmp[2] = attr >> 24, tmp[3] = attr >> 16, tmp[4] = attr >> 8, tmp[5] = attr;
	if (n > sizeof tmp)
		n = sizeof tmp;
	memcpy(G(buf), tmp, n);
	ST32(pb + 40, n);   // ioActCount
	ST16(pb + 16, 0);   // ioResult
	RET_OK(c);
}

// ---- CFURL



// CFURLGetFSRef(url, FSRef *) -> Boolean

// ---- MathLib and libm

// compound(rate, periods) = (1 + rate)^periods; annuity(rate, periods) = (1 - (1 + rate)^-periods) / rate
// randomx(double *seed): Lehmer generator, 16807 mod 2^31-1
// __fpclassify: MSL values FP_NAN 1, FP_INFINITE 2, FP_ZERO 3, FP_NORMAL 4, FP_SUBNORMAL 5
static int msl_class(double d)
{
	switch (fpclassify(d)) {
	case FP_NAN: return 1;
	case FP_INFINITE: return 2;
	case FP_ZERO: return 3;
	case FP_SUBNORMAL: return 5;
	default: return 4;
	}
}
// extended80 <-> double (long double is double here)

// str2dec(const char *s, short *ix, decimal *d, short *vp): parse a number
// at s[*ix] into a SANE decimal record (sgn, exp, sig as up to 36 digits)

// ---- Script Manager

// GetScriptVariable(script, selector): Roman on a US system
static void sh_GetScriptVariable(PPC *c)
{
	switch ((int16_t)A(1)) {
	case 0x0c: case 0x10: RET(1); break;          // smScriptSysFond / smScriptAppFond: Geneva... use applFont
	case 0x0e: case 0x12: RET(12); break;         // smScriptSysFondSize / smScriptAppFondSize
	case 0x0a: RET(0); break;                     // smScriptLang: English
	default: RET(0); break;
	}
}

// ---- Palette Manager and PixMaps (the screen is direct color: palettes have no effect)

// GetNewPalette(id): a copy of the 'pltt' resource
static void sh_GetNewPalette(PPC *c)
{
	uint32_t h = res_get('pltt', (int16_t)A(0), 0);
	RET(h ? NewHandleFrom(G(HP(h)), HSize(h)) : 0);
}
static void sh_SetEntryUsage(PPC *c) { (void)c; }

// NewPixMap(): a 32-bit direct PixMap with an empty color table
static void sh_NewPixMap(PPC *c)
{
	uint32_t h = NewHandleClearG(50), p = HP(h);
	uint32_t ct = NewHandleClearG(16);
	ST16(HP(ct) + 6, 0);            // ctSize: one entry
	ST16(p + 4, 0x8000);            // rowBytes: a PixMap
	ST32(p + 22, 72 << 16);         // hRes
	ST32(p + 26, 72 << 16);         // vRes
	ST16(p + 30, 16);               // pixelType: RGBDirect
	ST16(p + 32, 32);               // pixelSize
	ST16(p + 34, 3);                // cmpCount
	ST16(p + 36, 8);                // cmpSize
	ST32(p + 42, ct);               // pmTable
	RET(h);
}

// ---- Picture Utilities

// GetPictInfo(PicHandle, PictInfo *, verb, colorsRequested, colorPickMethod, version): the frame
// and resolution; no color survey
static void sh_GetPictInfo(PPC *c)
{
	uint32_t pic = A(0), pi = A(1);
	if (!is_handle(pic) || !HP(pic)) {
		RET(-128);
		return;
	}
	memset(G(pi), 0, 104);
	ST16(pi + 0, (uint16_t)A(5));        // version
	ST32(pi + 14, 72 << 16);             // hRes
	ST32(pi + 18, 72 << 16);             // vRes
	ST16(pi + 22, 32);                   // depth
	memcpy(G(pi + 24), G(HP(pic) + 2), 8);   // sourceRect: picFrame
	RET(0);
}

static const ShimDef awshims[] = {
	S(GetScriptVariable), S(GetNewPalette), S(SetEntryUsage), S(NewPixMap), S(GetPictInfo),
	S(FreeMem), S(MaxMem), S(PurgeSpace), S(CompactMem), S(PurgeMem), S(ReserveMem), S(StackSpace),
	S(TempFreeMem), S(TempMaxMem),
	S(Enqueue), S(Dequeue), S(NavServicesCanRun), S(NavLibraryVersion),
	S(FontToScript), S(FontScript), S(PBHGetVolParmsSync),
};
REGISTER(awshims)
