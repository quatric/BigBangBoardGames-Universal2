// CFBundle for code translated with the app.
// OpenPlay finds its own framework by identifier and loads its network
// modules (tcpip.so.bundle in its Resources) with CFBundleLoadExecutable and
// CFBundleGetFunctionPointerForName. The frameworks and modules are translated
// into the executable (xlate/app.sh), so nothing of theirs is ever loaded by
// dyld: a framework is unknown to CFBundleGetBundleWithIdentifier, and a
// module's executable is an empty stub. Loading such a bundle is already done,
// and its functions are the translated image's exports.
#import <Foundation/Foundation.h>
#include "rt.h"

// the image translated from a bundle's executable (install name below
// @executable_path), or NULL
static XLImage *image_of(CFBundleRef b)
{
	if (!b)
		return NULL;
	CFURLRef u = CFBundleCopyExecutableURL(b);
	if (!u)
		return NULL;
	char path[PATH_MAX];
	Boolean ok = CFURLGetFileSystemRepresentation(u, true, (UInt8 *)path, sizeof path);
	CFRelease(u);
	if (!ok)
		return NULL;
	char want[PATH_MAX];
	if (!realpath(path, want))
		return NULL;
	NSString *dir = [[[NSBundle mainBundle] executablePath] stringByDeletingLastPathComponent];
	for (XLImage *im = xl_images; im; im = im->next) {
		if (!im->install || strncmp(im->install, "@executable_path/", 17))
			continue;
		NSString *p = [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:im->install + 17]];
		char have[PATH_MAX];
		if (realpath([p fileSystemRepresentation], have) && !strcmp(have, want))
			return im;
	}
	return NULL;
}

static CFBundleRef B(uint32_t h) { return (CFBundleRef)xl_p(h); }

static void sh_CFBundleGetBundleWithIdentifier(XLCPU *c)
{
	CFStringRef ident = (CFStringRef)xl_p(xl_arg(c, 0));
	CFBundleRef b = ident ? CFBundleGetBundleWithIdentifier(ident) : NULL;
	if (!b && ident) {
		// a private framework of the app (its code is in the executable)
		NSString *want = (__bridge NSString *)ident;
		NSString *fw = [[NSBundle mainBundle] privateFrameworksPath];
		for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:fw error:nil]) {
			NSBundle *nb = [NSBundle bundleWithPath:[fw stringByAppendingPathComponent:n]];
			if ([[nb bundleIdentifier] isEqualToString:want]) {
				NSURL *u = [nb bundleURL];
				b = CFBundleCreate(NULL, (__bridge CFURLRef)u);   // kept: "get" bundles live as long as the app
				break;
			}
		}
	}
	if (xl_verbose)
		xl_log("CFBundleGetBundleWithIdentifier %s -> %p", ident ? [(__bridge NSString *)ident UTF8String] : "(null)", b);
	xl_ret(c, b ? xl_hobj((__bridge id)b) : 0);
}

static void sh_CFBundleLoadExecutable(XLCPU *c)
{
	CFBundleRef b = B(xl_arg(c, 0));
	xl_ret(c, image_of(b) ? 1 : (b && CFBundleLoadExecutable(b)));
}

static void sh_CFBundleIsExecutableLoaded(XLCPU *c)
{
	CFBundleRef b = B(xl_arg(c, 0));
	xl_ret(c, image_of(b) ? 1 : (b && CFBundleIsExecutableLoaded(b)));
}

static void sh_CFBundleUnloadExecutable(XLCPU *c)
{
	CFBundleRef b = B(xl_arg(c, 0));
	if (b && !image_of(b))
		CFBundleUnloadExecutable(b);
	xl_ret(c, 0);
}

// a translated image's exported function, else a host function (as a thunk)
static uint32_t function_named(CFBundleRef b, CFStringRef name)
{
	if (!b || !name)
		return 0;
	XLImage *im = image_of(b);
	char n[512];
	n[0] = '_';
	if (!CFStringGetCString(name, n + 1, sizeof n - 1, kCFStringEncodingUTF8))
		return 0;
	if (im) {
		for (size_t k = 0; k < im->nexports; k++)
			if (!strcmp(im->exports[k].name, n))
				return im->exports[k].addr + *im->slide;
		xl_log("CFBundleGetFunctionPointerForName: %s not exported by %s", n, im->name);
		return 0;
	}
	if (!CFBundleGetFunctionPointerForName(b, name))
		return 0;
	uint32_t g = xl_lookup_export(n);
	return g ? g : xl_thunk_for(strdup(n));
}

static void sh_CFBundleGetFunctionPointerForName(XLCPU *c)
{
	xl_ret(c, function_named(B(xl_arg(c, 0)), (CFStringRef)xl_p(xl_arg(c, 1))));
}

static void sh_CFBundleGetFunctionPointersForNames(XLCPU *c)
{
	CFBundleRef b = B(xl_arg(c, 0));
	CFArrayRef names = (CFArrayRef)xl_p(xl_arg(c, 1));
	uint32_t out = xl_arg(c, 2);
	CFIndex n = names ? CFArrayGetCount(names) : 0;
	for (CFIndex i = 0; i < n; i++)
		*(uint32_t *)GP(out + 4 * i) = function_named(b, CFArrayGetValueAtIndex(names, i));
	xl_ret(c, 0);
}

static const struct { const char *name; XLShim fn; } cfbundle_shims[] = {
	{"_CFBundleGetBundleWithIdentifier", sh_CFBundleGetBundleWithIdentifier},
	{"_CFBundleLoadExecutable", sh_CFBundleLoadExecutable},
	{"_CFBundleIsExecutableLoaded", sh_CFBundleIsExecutableLoaded},
	{"_CFBundleUnloadExecutable", sh_CFBundleUnloadExecutable},
	{"_CFBundleGetFunctionPointerForName", sh_CFBundleGetFunctionPointerForName},
	{"_CFBundleGetFunctionPointersForNames", sh_CFBundleGetFunctionPointersForNames},
	{0}
};

XLShim xl_find_cfbundle_shim(const char *name)
{
	for (int i = 0; cfbundle_shims[i].name; i++)
		if (!strcmp(cfbundle_shims[i].name, name))
			return cfbundle_shims[i].fn;
	return NULL;
}
