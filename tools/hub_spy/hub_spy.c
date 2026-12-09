// Loaded into a re-signed copy of Tangent Hub (DYLD_INSERT_LIBRARIES) to log what it writes to the
// Element panels. Tangent Hub reaches the panels through IOKit plug-in interfaces (COM vtables), so this
// wraps IOCreatePlugInInterfaceForService, logs every interface it asks for, and wraps the write calls of
// the HID and USB interface vtables. Log: $HUB_SPY_LOG (default /tmp/hub_spy.log).
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/hid/IOHIDLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <pthread.h>
#include <sys/socket.h>

static FILE *out;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static double t0;

static double now(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec / 1e9; }

static void logf_(const char *fmt, ...) {
    pthread_mutex_lock(&lock);
    if (!out) { const char *p = getenv("HUB_SPY_LOG"); out = fopen(p ? p : "/tmp/hub_spy.log", "a"); t0 = now(); }
    if (out) {
        fprintf(out, "%9.3f ", now() - t0);
        va_list ap; va_start(ap, fmt); vfprintf(out, fmt, ap); va_end(ap);
        fputc('\n', out); fflush(out);
    }
    pthread_mutex_unlock(&lock);
}

static void hexlog(const char *what, void *obj, const void *buf, size_t len) {
    char line[4096]; size_t n = 0;
    const unsigned char *b = buf;
    for (size_t i = 0; i < len && n + 4 < sizeof line; i++) n += snprintf(line + n, sizeof line - n, "%02x ", b[i]);
    line[n] = 0;
    logf_("%s obj=%p len=%zu %s", what, obj, len, line);
}

static void uuidlog(const char *what, CFUUIDRef u) {
    CFUUIDBytes b = CFUUIDGetUUIDBytes(u);
    logf_("%s %02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X", what,
          b.byte0, b.byte1, b.byte2, b.byte3, b.byte4, b.byte5, b.byte6, b.byte7,
          b.byte8, b.byte9, b.byte10, b.byte11, b.byte12, b.byte13, b.byte14, b.byte15);
}

// ---- Wrapped vtables. Each wrapped object gets a private copy of its vtable with some entries replaced.

#define SLOTS 96
typedef struct { void *vt[SLOTS]; void *orig[SLOTS]; } Table;

// Find the original function for a slot of a wrapped object: the copy keeps the originals after the table.
static void *orig_of(void *obj, int slot) { Table *t = *(Table **)obj; return t->orig[slot]; }

static Table *tables[256]; static int ntables;
static Table *wrap(void *obj) {
    void **vt = *(void ***)obj;
    for (int i = 0; i < ntables; i++) if ((void *)tables[i] == (void *)vt) return tables[i];  // already ours
    Table *t = calloc(1, sizeof(Table));
    memcpy(t->vt, vt, sizeof(void *) * SLOTS);
    memcpy(t->orig, vt, sizeof(void *) * SLOTS);
    *(Table **)obj = t;
    if (ntables < 256) tables[ntables++] = t;
    return t;
}

// IOHIDDeviceInterface (and 121/122): setReport is slot index of field setReport.
#define SLOT(type, field) ((int)(offsetof(type, field) / sizeof(void *)))

static IOReturn hid_setReport(void *self, IOHIDReportType type, UInt32 id, void *buf, UInt32 size,
                              UInt32 timeout, IOHIDReportCallbackFunction cb, void *target, void *refcon) {
    char what[64]; snprintf(what, sizeof what, "HID setReport type=%d id=%u", type, (unsigned)id);
    hexlog(what, self, buf, size);
    typedef IOReturn (*F)(void *, IOHIDReportType, UInt32, void *, UInt32, UInt32, IOHIDReportCallbackFunction, void *, void *);
    return ((F)orig_of(self, SLOT(IOHIDDeviceInterface122, setReport)))(self, type, id, buf, size, timeout, cb, target, refcon);
}

// IOUSBInterfaceInterface: WritePipe, WritePipeTO, WritePipeAsync, ControlRequest.
static IOReturn usb_WritePipe(void *self, UInt8 pipe, void *buf, UInt32 size) {
    char what[64]; snprintf(what, sizeof what, "USB WritePipe pipe=%u", pipe);
    hexlog(what, self, buf, size);
    typedef IOReturn (*F)(void *, UInt8, void *, UInt32);
    return ((F)orig_of(self, SLOT(IOUSBInterfaceInterface, WritePipe)))(self, pipe, buf, size);
}
static IOReturn usb_WritePipeTO(void *self, UInt8 pipe, void *buf, UInt32 size, UInt32 a, UInt32 b) {
    char what[64]; snprintf(what, sizeof what, "USB WritePipeTO pipe=%u", pipe);
    hexlog(what, self, buf, size);
    typedef IOReturn (*F)(void *, UInt8, void *, UInt32, UInt32, UInt32);
    return ((F)orig_of(self, SLOT(IOUSBInterfaceInterface190, WritePipeTO)))(self, pipe, buf, size, a, b);
}
static IOReturn usb_WritePipeAsync(void *self, UInt8 pipe, void *buf, UInt32 size, IOAsyncCallback1 cb, void *ref) {
    char what[64]; snprintf(what, sizeof what, "USB WritePipeAsync pipe=%u", pipe);
    hexlog(what, self, buf, size);
    typedef IOReturn (*F)(void *, UInt8, void *, UInt32, IOAsyncCallback1, void *);
    return ((F)orig_of(self, SLOT(IOUSBInterfaceInterface, WritePipeAsync)))(self, pipe, buf, size, cb, ref);
}
static IOReturn usb_ControlRequest(void *self, UInt8 pipe, IOUSBDevRequest *r) {
    logf_("USB ControlRequest obj=%p pipe=%u reqType=%02x req=%02x value=%04x index=%04x len=%u",
          self, pipe, r->bmRequestType, r->bRequest, r->wValue, r->wIndex, r->wLength);
    if (r->pData && r->wLength && !(r->bmRequestType & 0x80)) hexlog("  data", self, r->pData, r->wLength);
    typedef IOReturn (*F)(void *, UInt8, IOUSBDevRequest *);
    return ((F)orig_of(self, SLOT(IOUSBInterfaceInterface, ControlRequest)))(self, pipe, r);
}

static int isUUID(REFIID iid, CFUUIDRef u) {
    CFUUIDBytes b = CFUUIDGetUUIDBytes(u);
    return memcmp(&iid, &b, sizeof b) == 0;
}

static int isUSBInterface(REFIID iid) {
    CFUUIDRef ids[] = { kIOUSBInterfaceInterfaceID, kIOUSBInterfaceInterfaceID182, kIOUSBInterfaceInterfaceID183,
        kIOUSBInterfaceInterfaceID190, kIOUSBInterfaceInterfaceID192, kIOUSBInterfaceInterfaceID197,
        kIOUSBInterfaceInterfaceID220, kIOUSBInterfaceInterfaceID245, kIOUSBInterfaceInterfaceID300,
        kIOUSBInterfaceInterfaceID500, kIOUSBInterfaceInterfaceID550, kIOUSBInterfaceInterfaceID650,
        kIOUSBInterfaceInterfaceID700, kIOUSBInterfaceInterfaceID800, kIOUSBInterfaceInterfaceID942 };
    for (size_t i = 0; i < sizeof ids / sizeof ids[0]; i++) if (isUUID(iid, ids[i])) return 1;
    return 0;
}

static HRESULT plugin_QueryInterface(void *self, REFIID iid, LPVOID *ppv) {
    CFUUIDRef u = CFUUIDCreateFromUUIDBytes(NULL, iid);
    uuidlog("QueryInterface", u);
    CFRelease(u);
    typedef HRESULT (*F)(void *, REFIID, LPVOID *);
    HRESULT h = ((F)orig_of(self, SLOT(IOCFPlugInInterface, QueryInterface)))(self, iid, ppv);
    if (h != S_OK || !ppv || !*ppv) return h;
    void *obj = *ppv;
    if (isUUID(iid, kIOHIDDeviceInterfaceID) || isUUID(iid, kIOHIDDeviceInterfaceID121) || isUUID(iid, kIOHIDDeviceInterfaceID122)) {
        Table *t = wrap(obj);
        t->vt[SLOT(IOHIDDeviceInterface122, setReport)] = (void *)hid_setReport;
        logf_("  wrapped HID interface %p", obj);
    } else if (isUSBInterface(iid)) {
        // Any IOUSBInterfaceInterface version: the write calls sit at the same slots in every version.
        Table *t = wrap(obj);
        t->vt[SLOT(IOUSBInterfaceInterface, WritePipe)] = (void *)usb_WritePipe;
        t->vt[SLOT(IOUSBInterfaceInterface, WritePipeAsync)] = (void *)usb_WritePipeAsync;
        t->vt[SLOT(IOUSBInterfaceInterface, ControlRequest)] = (void *)usb_ControlRequest;
        t->vt[SLOT(IOUSBInterfaceInterface190, WritePipeTO)] = (void *)usb_WritePipeTO;
        logf_("  wrapped USB interface %p", obj);
    } else {
        logf_("  not wrapped (unknown interface)");
    }
    return h;
}

static kern_return_t my_IOCreatePlugInInterfaceForService(io_service_t service, CFUUIDRef pluginType, CFUUIDRef interfaceType,
                                                          IOCFPlugInInterface ***theInterface, SInt32 *theScore) {
    kern_return_t r = IOCreatePlugInInterfaceForService(service, pluginType, interfaceType, theInterface, theScore);
    CFTypeRef name = IORegistryEntryCreateCFProperty(service, CFSTR("USB Product Name"), NULL, 0);
    char n[128] = "?";
    if (name && CFGetTypeID(name) == CFStringGetTypeID()) CFStringGetCString(name, n, sizeof n, kCFStringEncodingUTF8);
    if (name) CFRelease(name);
    uuidlog("CreatePlugIn type", pluginType);
    logf_("  service=%s result=%x", n, r);
    if (r == KERN_SUCCESS && theInterface && *theInterface) {
        Table *t = wrap(*theInterface);
        t->vt[SLOT(IOCFPlugInInterface, QueryInterface)] = (void *)plugin_QueryInterface;
    }
    return r;
}

// Hub <-> app traffic on TCP (UDP sendto/recvfrom too, logged the same way).
static ssize_t my_send(int fd, const void *buf, size_t len, int flags) {
    ssize_t r = send(fd, buf, len, flags);
    char what[48]; snprintf(what, sizeof what, "TCP send fd=%d", fd);
    if (r > 0) hexlog(what, NULL, buf, (size_t)r);
    return r;
}
static ssize_t my_recv(int fd, void *buf, size_t len, int flags) {
    ssize_t r = recv(fd, buf, len, flags);
    char what[48]; snprintf(what, sizeof what, "TCP recv fd=%d", fd);
    if (r > 0) hexlog(what, NULL, buf, (size_t)r);
    return r;
}

__attribute__((used)) static struct { const void *replacement, *replacee; } interposers[] __attribute__((section("__DATA,__interpose"))) = {
    { (const void *)my_IOCreatePlugInInterfaceForService, (const void *)IOCreatePlugInInterfaceForService },
    { (const void *)my_send, (const void *)send },
    { (const void *)my_recv, (const void *)recv },
};
