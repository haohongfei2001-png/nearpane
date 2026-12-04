// Derived from stage-manager 69a7366 src/platform/spaces/ffi.rs (MIT, Eugene Tiutiunnyk).
// Nearpane validates the actual method ABI and never dispatches an object-returning call as void or vice versa.
#import "platform.h"
#import "../corner/scope_binding.h"
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>
#import <math.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <libproc.h>
#import <sys/sysctl.h>
#import <unistd.h>
#import <limits.h>
#import <stdio.h>
#import <stdlib.h>
#import "binding-attributes.h"
#import "departure-identity.h"
#import "minimized-surface.h"

static const char *sky_path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight";
typedef CFArrayRef (*CopyManaged)(int);
typedef CFArrayRef (*CopySpaces)(int,int);
typedef CFArrayRef (*CopyForWindow)(int,int,CFArrayRef);
typedef CFArrayRef (*CopyWindowIDs)(int,uint32_t,CFArrayRef,uint32_t,uint64_t *,uint64_t *);
typedef uint64_t (*CreateSpace)(int,int,int);
typedef int (*DestroySpace)(int,uint64_t);
typedef int (*AddRemove)(int,uint64_t,CFArrayRef,int);
static struct {
    int (*connection)(void);
    CopyManaged managed; CopySpaces spaces; CopyForWindow membership; CopyWindowIDs occupants;
    CreateSpace create; DestroySpace destroy; AddRemove add;
    int (*space_type)(int,uint64_t);
    Class cls; SEL init, perform; bool returnsObject; uint32_t flags;
} api;

static BOOL signedImageAddress(const void *address) {
    Dl_info image = {0};
    return address && dladdr(address, &image) && image.dli_fname &&
        (!strcmp(image.dli_fname,sky_path) || !strcmp(image.dli_fname,"/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"));
}

static char methodType(Method method, int argument) {
    char buffer[96] = {0};
    if (argument < 0) method_getReturnType(method,buffer,sizeof(buffer));
    else method_getArgumentType(method,(unsigned)argument,buffer,sizeof(buffer));
    if (!buffer[0]) return 0;
    // Only object and integer encodings reviewed for this selector/architecture are callable.
    return (buffer[1] == 0 || (buffer[0] == '@' && buffer[1] == '"')) ? buffer[0] : 0;
}
static BOOL signature(Method method, const char *arguments, char result) {
    if (!method || !signedImageAddress((const void *)method_getImplementation(method)) ||
        method_getNumberOfArguments(method) != strlen(arguments) || methodType(method,-1) != result) return NO;
    for (unsigned i=0;i<strlen(arguments);i++) if (methodType(method,(int)i) != arguments[i]) return NO;
    return YES;
}

int32_t np_stage_symbols(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *lib = dlopen(sky_path, RTLD_LOCAL | RTLD_NOW);
        if (!lib) return;
#define LOAD(field, name) do { void *address = dlsym(lib,name); if (signedImageAddress(address)) api.field = (__typeof__(api.field))address; } while(0)
        LOAD(connection,"SLSMainConnectionID"); LOAD(managed,"SLSCopyManagedDisplaySpaces"); LOAD(spaces,"SLSCopySpaces");
        LOAD(membership,"SLSCopySpacesForWindows"); LOAD(occupants,"SLSCopyWindowsWithOptionsAndTags");
        LOAD(create,"SLSSpaceCreate"); LOAD(destroy,"SLSSpaceDestroy"); LOAD(add,"SLSSpaceAddWindowsAndRemoveFromSpaces");
        LOAD(space_type,"SLSSpaceGetType");
#undef LOAD
        if (api.connection && api.managed && api.spaces && api.membership && api.occupants && api.create && api.destroy) api.flags |= 1;
        if (api.add) api.flags |= 2;
        Class cls = objc_lookUpClass("SLSBridgedSpaceAddWindowsAndRemoveFromSpacesOperation");
        SEL initializer = sel_registerName("initWithSpaceID:windows:options:"), perform = sel_registerName("performWithWMBridgeDelegate");
        Method i = cls ? class_getInstanceMethod(cls,initializer) : NULL, f = cls ? class_getInstanceMethod(cls,perform) : NULL;
        if (cls && signedImageAddress((__bridge const void *)cls) && signature(i,"@:Q@I",'@') &&
            (signature(f,"@:",'v') || signature(f,"@:",'@'))) {
            api.cls=cls; api.init=initializer; api.perform=perform;
            api.returnsObject=methodType(f,-1)=='@'; api.flags |= 4;
        }
    });
    return api.flags;
}

int32_t np_stage_sip_enabled(void) {
    int (*configuration)(uint32_t *) = dlsym(RTLD_DEFAULT,"csr_get_active_config");
    uint32_t flags = UINT32_MAX;
    return configuration && configuration(&flags)==0 ? (int32_t)(flags==0) : -1;
}
int32_t np_stage_target_build(void) {
#if !defined(__arm64__)
    return 0;
#else
    char build[64] = {0}; size_t len=sizeof(build);
    if (sysctlbyname("kern.osversion",build,&len,NULL,0) || len<4 || len>sizeof(build) ||
        strncmp(build,"26",2) || build[2]<'A' || build[2]>'Z') return 0;
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    // Ordinary point updates and display changes do not require a machine-specific
    // qualification. Keep the established OS/ABI family, SIP and real route checks.
    if (v.majorVersion!=27) return 0;
    return np_stage_sip_enabled()==1 && getuid()==geteuid() && getuid()!=0 && (np_stage_symbols() & 5)==5;
#endif
}
int32_t np_stage_candidate_supported(void) {
#if !defined(__arm64__)
    return 0;
#else
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    // Availability is established by the actual ABI below and per-move readbacks.
    // SIP posture is recorded separately; a hosted run is not a target-device result.
    BOOL recent = v.majorVersion >= 27 || (v.majorVersion == 26 && v.minorVersion >= 4);
    return recent && getuid() == geteuid() && getuid() != 0 && (np_stage_symbols() & 5) == 5;
#endif
}
int32_t np_stage_connection(void) { np_stage_symbols(); return api.connection ? api.connection() : 0; }
static bool same(int connection) { return connection>0 && np_stage_connection()==connection; }

static NSArray *copied(CFArrayRef raw) {
    if (!raw) return nil;
    if (CFGetTypeID(raw)!=CFArrayGetTypeID()) { CFRelease(raw); return nil; }
    return CFBridgingRelease(raw);
}
static BOOL exactNumber(id value, uint64_t *out, BOOL zero) {
    if (!value || CFGetTypeID((__bridge CFTypeRef)value)!=CFNumberGetTypeID() || CFNumberIsFloatType((__bridge CFNumberRef)value)) return NO;
    int64_t n = 0;
    if (!CFNumberGetValue((__bridge CFNumberRef)value,kCFNumberSInt64Type,&n) || n<0 || (!zero && !n)) return NO;
    *out=(uint64_t)n;return YES;
}
static int copyNumbers(NSArray *values,uint64_t *out,uint32_t cap) {
    if (!values || !out || !cap || values.count>cap) return -1;
    for (NSUInteger i=0; i<values.count; i++) if (!exactNumber(values[i],out+i,NO)) return -1;
    return (int)values.count;
}
static int topologyFailure(const char *phase,int32_t managed,int32_t inventory) {
    if(getenv("NP_SPACES_TOPOLOGY_TRACE")) {
        fprintf(stderr,"{\"event\":\"spacesTopology\",\"phase\":\"%s\",\"managedCount\":%d,\"inventoryCount\":%d}\n",
            phase,managed,inventory);
        fflush(stderr);
    }
    return -1;
}
int32_t np_stage_desktops(int32_t c,NPStageDesktop *out,uint32_t cap) {
    @autoreleasepool { @try {
        if (!same(c) || !api.managed || !out || !cap) return topologyFailure("connection-or-buffer",-1,-1);
        NSArray *list=copied(api.managed(c));
        if (!list.count || list.count>32) return topologyFailure("managed-display-list",(int32_t)list.count,-1);
        unsigned index=0;
        for (id obj in list) {
            if (![obj isKindOfClass:NSDictionary.class]) return topologyFailure("managed-display-record",(int32_t)list.count,-1);
            NSDictionary *d=obj;
            NSString *token=d[@"Display Identifier"];
            NSUUID *display=[token isEqual:@"Main"] ? nc_single_main_uuid(list.count) : nc_uuid(token);
            NSDictionary *front=d[@"Current Space"]; NSArray *spaces=d[@"Spaces"];
            if (!display) return topologyFailure("physical-display-identity",(int32_t)list.count,-1);
            if (![front isKindOfClass:NSDictionary.class] || ![spaces isKindOfClass:NSArray.class] || !spaces.count)
                return topologyFailure("current-or-roster-missing",(int32_t)list.count,-1);
            uint64_t current=nc_space_number(front).unsignedLongLongValue;
            NSNumber *currentKind=nc_integer(front[@"type"]);
            NSUUID *currentUUID=nc_uuid(front[@"uuid"]);
            if (!current || !currentUUID || !currentKind) return topologyFailure("current-record-identity",(int32_t)list.count,-1);
            if (nc_direct_home(c,token)!=current) return topologyFailure("current-direct-readback",(int32_t)list.count,-1);
            unsigned found=0;
            for (id record in spaces) {
                if (index>=cap || ![record isKindOfClass:NSDictionary.class]) return topologyFailure("roster-capacity-or-record",(int32_t)list.count,-1);
                NSDictionary *row=record; uint64_t kind=0; NPStageDesktop *s=&out[index++];
                memset(s,0,sizeof(*s));
                s->id=nc_space_number(row).unsignedLongLongValue;
                NSUUID *uuid=nc_uuid(row[@"uuid"]);
                BOOL absentUUID=!row[@"uuid"] || ([row[@"uuid"] isKindOfClass:NSString.class] && ![row[@"uuid"] length]);
                s->current=(s->id==current);
                // Fresh macOS VM accounts can retain an uninitialized, inactive
                // Desktop 1 with uuid="" after the system creates a real Desktop 2.
                // Preserve it as an ID/type/order observation, never invent a UUID
                // or allow it to authorize a current/home window transaction.
                if (!s->id || (!uuid && (s->current || !absentUUID)) ||
                    !exactNumber(row[@"type"],&kind,YES) || kind>INT32_MAX)
                    return topologyFailure("roster-record-identity",(int32_t)list.count,-1);
                if(uuid)[uuid getUUIDBytes:s->uuid];
                [display getUUIDBytes:s->display];
                s->kind=(int32_t)kind;
                if (s->current && (![uuid isEqual:currentUUID] || kind!=currentKind.unsignedLongLongValue))
                    return topologyFailure("current-roster-disagreement",(int32_t)list.count,-1);
                found+=s->current;
            }
            if (found!=1 || nc_direct_home(c,token)!=current ||
                ([token isEqual:@"Main"] && ![display isEqual:nc_single_main_uuid(list.count)]))
                return topologyFailure("current-or-display-changed",(int32_t)list.count,-1);
        }
        return same(c) ? (int)index : topologyFailure("connection-changed",(int32_t)list.count,-1);
    } @catch (NSException *e) { return topologyFailure("exception",-1,-1); } }
}
int32_t np_stage_all_spaces(int32_t c,uint64_t *out,uint32_t cap) {
    @autoreleasepool { @try { return same(c)&&api.spaces ? copyNumbers(copied(api.spaces(c,15)),out,cap) : -1; }
        @catch(NSException *e) { return -1; } }
}
int32_t np_stage_space_type(int32_t c,uint64_t space,int32_t *out) {
    @try {
        if(!same(c)||!api.space_type||!space||!out)return 0;
        int kind=api.space_type(c,space);
        if(kind<0||!same(c))return 0;
        *out=kind;return 1;
    } @catch(NSException *e) { return 0; }
}
static int compareIDs(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}
// On 26A428 SLSCopySpaces(mask=15) can list a managed full-screen Space twice.
// Preserve both occurrences in the baseline, comparisons, and durable journal.
static BOOL validateInventory(uint64_t *ids, size_t n, const NPStageDesktop *managed, size_t count) {
    if (!ids || !managed || !n || !count) return NO;
    qsort(ids, n, sizeof(*ids), compareIDs);
    if (!ids[0]) return NO;
    for (size_t i = 0; i < count; i++) {
        if (!bsearch(&managed[i].id, ids, n, sizeof(*ids), compareIDs)) return NO;
        for (size_t j = 0; j < i; j++) if (managed[j].id == managed[i].id) return NO;
    }
    for (size_t i = 1; i < n; i++) {
        if (ids[i] != ids[i-1]) continue;
        if (i + 1 < n && ids[i+1] == ids[i]) return NO;
        BOOL fullScreen = NO;
        for (size_t j = 0; j < count; j++)
            if (managed[j].id == ids[i] && managed[j].kind == 4) fullScreen = YES;
        if (!fullScreen) return NO;
    }
    return YES;
}
int32_t np_stage_checked_inventory(int32_t c, uint64_t *out, uint32_t cap) {
    NPStageDesktop managed[512];
    int n = np_stage_all_spaces(c, out, cap);
    int count = np_stage_desktops(c, managed, 512);
    return n > 0 && count > 0 && validateInventory(out, (size_t)n, managed, (size_t)count) && same(c)
        ? n : topologyFailure("checked-inventory",count,n);
}
int32_t np_stage_membership(int32_t c,uint32_t num,uint64_t *out,uint32_t cap) {
    @autoreleasepool { @try { return same(c)&&api.membership&&num ? copyNumbers(copied(api.membership(c,15,(__bridge CFArrayRef)@[@(num)])),out,cap) : -1; }
        @catch(NSException *e) { return -1; } }
}
int32_t np_stage_occupants(int32_t c,uint64_t space,uint64_t *out,uint32_t cap) {
    @autoreleasepool { @try {
        uint64_t set=0,clear=0;
        return same(c)&&api.occupants&&space ? copyNumbers(copied(api.occupants(c,0,(__bridge CFArrayRef)@[@(space)],7,&set,&clear)),out,cap) : -1;
    } @catch(NSException *e) { return -1; } }
}
static uint64_t birth(int32_t pid) {
    struct proc_bsdinfo info={0};
    return pid>1 && proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info))==sizeof(info) &&
        info.pbi_pid==(uint32_t)pid && info.pbi_uid==getuid() && info.pbi_start_tvsec && info.pbi_start_tvusec<1000000
        ? info.pbi_start_tvsec*1000000+info.pbi_start_tvusec : 0;
}
// CGWindowListCreate stores raw CGWindowIDs, not CFNumbers. Keep every layer
// and offscreen surface, including unclassified auxiliary windows of this owner.
static NSSet<NSNumber *> *ownerCensusIDs(CFArrayRef numbers) {
    if (!numbers) return nil;
    CFIndex count=CFArrayGetCount(numbers);
    if (count<=0 || count>16384) return nil;
    NSMutableSet *ids=[NSMutableSet setWithCapacity:(NSUInteger)count];
    for (CFIndex i=0;i<count;i++) {
        uintptr_t value=(uintptr_t)CFArrayGetValueAtIndex(numbers,i);
        if (!value || value>UINT32_MAX) return nil;
        [ids addObject:@((uint32_t)value)];
    }
    return ids.count==(NSUInteger)count?ids:nil;
}
static int ownerCensusRows(NSSet<NSNumber *> *opening,NSArray *rows,NSSet<NSNumber *> *closing,
                           uint32_t original,int32_t pid,NPStageOwnerCensus *out) {
    if (!opening || !closing || ![opening isEqualToSet:closing]) return -3;
    if (!rows || rows.count!=opening.count) return -4;
    NSMutableSet *described=[NSMutableSet setWithCapacity:opening.count];
    uint32_t ownerCount=0;BOOL includesOriginal=NO;
    for (NSDictionary *row in rows) {
        uint64_t number=0,owner=0;
        if (![row isKindOfClass:NSDictionary.class] ||
            !exactNumber(row[(id)kCGWindowNumber],&number,NO) || number>UINT32_MAX ||
            !exactNumber(row[(id)kCGWindowOwnerPID],&owner,NO) || owner>INT32_MAX) return -5;
        [described addObject:@(number)];
        if (owner==(uint32_t)pid) {
            ownerCount++;
            if (number==original) includesOriginal=YES;
        }
    }
    if (![opening isEqualToSet:described]) return -5;
    out->owner_surfaces=ownerCount;
    out->original_present=includesOriginal;
    return includesOriginal && ownerCount==1 ? 1 : 0;
}
int32_t np_stage_owner_surface_census(uint32_t original,int32_t pid,uint64_t generation,NPStageOwnerCensus *out) {
    @autoreleasepool { @try {
        if (!out) return -1;
        *out=(NPStageOwnerCensus){0};
        if (!original || pid<=1 || !generation) return -1;
        if (birth(pid)!=generation) return -2;
        CFArrayRef first=CGWindowListCreate(kCGWindowListOptionAll,kCGNullWindowID);
        NSSet *opening=ownerCensusIDs(first);
        NSArray *rows=opening?CFBridgingRelease(CGWindowListCreateDescriptionFromArray(first)):nil;
        if (first) CFRelease(first);
        CFArrayRef last=CGWindowListCreate(kCGWindowListOptionAll,kCGNullWindowID);
        NSSet *closing=ownerCensusIDs(last);
        if (last) CFRelease(last);
        out->opening_count=(uint32_t)opening.count;
        out->description_count=(uint32_t)rows.count;
        out->closing_count=(uint32_t)closing.count;
        if (birth(pid)!=generation) return -2;
        return ownerCensusRows(opening,rows,closing,original,pid,out);
    } @catch(NSException *e) { return -6; } }
}
#include "owner-attachments.inc"
#include "owner-visibility-journal.inc"
uint64_t np_stage_hosted_self_birth(void) {
    @autoreleasepool {
        NSDictionary *env=NSProcessInfo.processInfo.environment;
        if (getuid()==0 || getuid()!=geteuid() ||
            ![env[@"GITHUB_ACTIONS"] isEqual:@"true"] || ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"] ||
            ![env[@"RUNNER_OS"] isEqual:@"macOS"] || ![env[@"NP_RUN_HOSTED_SPACES_TRIAL"] isEqual:@"1"]) return 0;
        return birth(getpid());
    }
}
static int screenContains(uint32_t number) {
    CFArrayRef ordered=CGWindowListCreate(kCGWindowListOptionOnScreenOnly,kCGNullWindowID);
    if (!ordered) return -1;
    CFIndex count=CFArrayGetCount(ordered);
    // These are unretained raw CGWindowIDs. No other window's description is requested.
    CFIndex found=count>0 && count<=8192 ? CFArrayGetCountOfValue(ordered,CFRangeMake(0,count),
        (const void *)(uintptr_t)number) : -1;
    CFRelease(ordered);
    return found==0 || found==1 ? (int)found : -1;
}
static int32_t windowReadFailure(uint32_t number,const char *phase,long long first,long long second) {
    if(getenv("NP_SPACES_LAUNCH_TRACE"))
        fprintf(stderr,"{\"event\":\"spacesCGReadFailure\",\"window\":%u,\"phase\":\"%s\",\"first\":%lld,\"second\":%lld}\n",
            number,phase,first,second);
    return -1;
}
static CFArrayRef departureDescriptions(CFArrayRef ids,void *context) {
    (void)context;
    return CGWindowListCreateDescriptionFromArray(ids);
}
static uint64_t departureBirth(int32_t pid,void *context) {
    (void)context;
    return birth(pid);
}
static double departureUptime(void *context) {
    (void)context;
    return NSProcessInfo.processInfo.systemUptime;
}
int32_t np_stage_departed(uint32_t number,int32_t pid,uint64_t started) {
    @autoreleasepool { @try {
        BOOL trace=getenv("NP_SPACES_LAUNCH_TRACE")!=NULL;
        NPStageDepartureRead read=np_stage_read_departure(number,pid,started,
            (NPStageDepartureReader){NULL,departureDescriptions,departureBirth,trace?departureUptime:NULL});
        if(trace)fprintf(stderr,"{\"event\":\"spacesDepartureTiming\",\"window\":%u,\"pid\":%d,\"state\":%d,\"phase\":\"%s\",\"beganUptime\":%.9f,\"endedUptime\":%.9f,\"durationMS\":%.3f,\"descriptionMS\":%.3f,\"birthMS\":%.3f}\n",
            number,pid,read.state,read.phase,read.began,read.ended,(read.ended-read.began)*1000,read.description_ms,read.birth_ms);
        return read.state;
    } @catch(NSException *e) { return windowReadFailure(number,"departure-exception",0,0); } }
}
typedef struct {
    BOOL enabled, descriptionReturned;
    uint32_t number, calls;
    int32_t pid, result, onscreen;
    uint64_t firstBirth, lastBirth;
    unsigned phase;
    double began, last, elapsed[5];
} NPWindowReadTiming;
static void windowReadTimingPhase(NPWindowReadTiming *timing,unsigned next) {
    if(!timing->enabled)return;
    double now=NSProcessInfo.processInfo.systemUptime;
    timing->elapsed[timing->phase]+=(now-timing->last)*1000;
    timing->phase=next;timing->last=now;
    if(next)timing->calls|=1u<<(next-1);
}
static void windowReadTimingEnd(NPWindowReadTiming *timing) {
    if(!timing->enabled)return;
    windowReadTimingPhase(timing,timing->phase);
    double total=(timing->last-timing->began)*1000;
    double other=fmax(0,total-timing->elapsed[1]-timing->elapsed[2]-timing->elapsed[3]-timing->elapsed[4]);
    fprintf(stderr,"{\"event\":\"spacesWindowReadTiming\",\"nestedInCallerRead\":true,\"window\":%u,\"pid\":%d,\"result\":%d,\"beganUptime\":%.9f,\"endedUptime\":%.9f,\"durationMS\":%.3f,\"activePhase\":%u,\"otherMS\":%.3f,\"descriptionMS\":%.3f,\"birthBeforeMS\":%.3f,\"onscreenIDsMS\":%.3f,\"birthAfterMS\":%.3f,\"descriptionCalled\":%s,\"descriptionReturned\":%s,\"birthBeforeCalled\":%s,\"birthBefore\":%llu,\"onscreenCalled\":%s,\"onscreenResult\":%d,\"birthAfterCalled\":%s,\"birthAfter\":%llu}\n",
        timing->number,timing->pid,timing->result,timing->began,timing->last,total,
        timing->phase,other,timing->elapsed[1],timing->elapsed[2],timing->elapsed[3],timing->elapsed[4],
        (timing->calls&1)?"true":"false",timing->descriptionReturned?"true":"false",
        (timing->calls&2)?"true":"false",(unsigned long long)timing->firstBirth,
        (timing->calls&4)?"true":"false",timing->onscreen,
        (timing->calls&8)?"true":"false",(unsigned long long)timing->lastBirth);
}
int32_t np_stage_window(uint32_t number,NPStageWindow *out) {
    @autoreleasepool {
        NPWindowReadTiming timing={.enabled=getenv("NP_SPACES_LAUNCH_TRACE")!=NULL,.number=number,.result=-1,.onscreen=-1};
        if(timing.enabled)timing.began=timing.last=NSProcessInfo.processInfo.systemUptime;
        @try {
        if (!number || !out) return windowReadFailure(number,"arguments",0,0);
        const void *raw=(const void *)(uintptr_t)number;
        CFArrayRef ids=CFArrayCreate(NULL,&raw,1,NULL);
        if (!ids) return windowReadFailure(number,"id-array",0,0);
        windowReadTimingPhase(&timing,1);
        CFArrayRef descriptions=CGWindowListCreateDescriptionFromArray(ids);
        timing.descriptionReturned=descriptions!=NULL;
        windowReadTimingPhase(&timing,0);
        NSArray *rows=copied(descriptions);CFRelease(ids);
        if (!rows || rows.count>1) return windowReadFailure(number,"description-count",rows!=nil,(long long)rows.count);
        if (!rows.count) { timing.result=0;return 0; }
        NSDictionary *r=rows[0];uint64_t n=0,p=0;
        if (![r isKindOfClass:NSDictionary.class] || !exactNumber(r[(id)kCGWindowNumber],&n,NO) || n!=number ||
            !exactNumber(r[(id)kCGWindowOwnerPID],&p,NO) || p>INT32_MAX) return windowReadFailure(number,"description-identity",(long long)n,(long long)p);
        timing.pid=(int32_t)p;
        NSNumber *layer=r[(id)kCGWindowLayer], *on=r[(id)kCGWindowIsOnscreen];
        windowReadTimingPhase(&timing,2);
        uint64_t owner=birth((int32_t)p);
        timing.firstBirth=owner;
        windowReadTimingPhase(&timing,0);
        if (!owner || ![layer isKindOfClass:NSNumber.class] || (on && CFGetTypeID((__bridge CFTypeRef)on)!=CFBooleanGetTypeID())) return windowReadFailure(number,"description-types",(long long)owner,on?CFGetTypeID((__bridge CFTypeRef)on):0);
        CGRect rect=CGRectNull;
        NSDictionary *bounds=r[(id)kCGWindowBounds];
        if (![bounds isKindOfClass:NSDictionary.class] || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&rect) ||
            !isfinite(rect.origin.x) || !isfinite(rect.origin.y) || !isfinite(rect.size.width) || !isfinite(rect.size.height) ||
            rect.size.width<=0 || rect.size.height<=0) return windowReadFailure(number,"geometry",0,0);
        windowReadTimingPhase(&timing,3);
        int visible=screenContains(number);
        timing.onscreen=visible;
        windowReadTimingPhase(&timing,0);
        // The optional onscreen property is often absent when a surface is parked.
        // An absent property alone cannot establish invisibility.
        if (visible<0 || (on && on.boolValue!=visible) || (visible && !on))
            return windowReadFailure(number,"onscreen-samples",on?on.boolValue:-1,visible);
        windowReadTimingPhase(&timing,4);
        uint64_t finalBirth=birth((int32_t)p);
        timing.lastBirth=finalBirth;
        windowReadTimingPhase(&timing,0);
        if(finalBirth!=owner)return windowReadFailure(number,"process-birth",(long long)owner,(long long)finalBirth);
        *out=(NPStageWindow){number,(int32_t)p,owner,(uint32_t)visible,layer.intValue==0,{rect.origin.x,rect.origin.y,rect.size.width,rect.size.height}};
        timing.result=1;return 1;
        } @catch(NSException *e) { return windowReadFailure(number,"exception",0,0); }
        @finally { windowReadTimingEnd(&timing); }
    }
}

int32_t np_stage_create(int32_t c,uint64_t *created) {
    @autoreleasepool { @try {
        if (!same(c) || !api.create || !created) return 0;
        *created=api.create(c,1,0);
        if(getenv("NP_SPACES_TOPOLOGY_TRACE"))
            fprintf(stderr,"{\"event\":\"spacesNativeMutation\",\"operation\":\"create\",\"space\":%llu,\"uptime\":%.9f}\n",
                    (unsigned long long)*created,NSProcessInfo.processInfo.systemUptime);
        return *created ? 1 : -1;
    } @catch(NSException *e) { return -1; } }
}
int32_t np_stage_destroy(int32_t c,uint64_t sid) {
    @autoreleasepool { @try {
        if (!same(c) || !api.destroy || !sid) return 0;
        int code=api.destroy(c,sid);
        if(getenv("NP_SPACES_TOPOLOGY_TRACE"))
            fprintf(stderr,"{\"event\":\"spacesNativeMutation\",\"operation\":\"destroy\",\"space\":%llu,\"result\":%d,\"uptime\":%.9f}\n",
                    (unsigned long long)sid,code,NSProcessInfo.processInfo.systemUptime);
        return code==0 ? 1 : -1;
    } @catch(NSException *e) { return -1; } }
}
@protocol NPAddRemove
- (instancetype)initWithSpaceID:(uint64_t)space windows:(NSArray *)windows options:(uint32_t)options;
@end
@protocol NPPerformVoid
- (void)performWithWMBridgeDelegate;
@end
@protocol NPPerformObject
- (id)performWithWMBridgeDelegate;
@end
int32_t np_stage_move(int32_t c,uint32_t route,uint32_t num,uint64_t sid,uint32_t mask) {
    @autoreleasepool { @try {
        if (!same(c) || !num || !sid || (mask!=7 && mask!=15)) return 0;
        NSArray *windows=@[@(num)];
        if (route==1 && api.add) return api.add(c,sid,(__bridge CFArrayRef)windows,(int)mask)==0 ? 1 : -1;
        if (route!=2 || !(api.flags&4)) return 0;
        Method initializer=class_getInstanceMethod(api.cls,api.init), perform=class_getInstanceMethod(api.cls,api.perform);
        if (!signature(initializer,"@:Q@I",'@') || !signature(perform,"@:",api.returnsObject?'@':'v')) return 0;
        id op=[(id<NPAddRemove>)[api.cls alloc] initWithSpaceID:sid windows:windows options:mask];
        if (!op || ![op isKindOfClass:api.cls] || class_getInstanceMethod(object_getClass(op),api.perform)!=perform) return 0;
        if (api.returnsObject) { (void)[(id<NPPerformObject>)op performWithWMBridgeDelegate]; }
        else { [(id<NPPerformVoid>)op performWithWMBridgeDelegate]; }
        return 1;
    } @catch(NSException *e) { return -1; } }
}

typedef AXError (*AXNumber)(AXUIElementRef, CGWindowID *);
static AXUIElementRef boundWindow(uint32_t n, int32_t pid, uint64_t started, AXUIElementRef retainedOffscreen, BOOL allowMinimized) CF_RETURNS_RETAINED;
typedef struct {
    AXUIElementRef original;
    BOOL unavailable;
    BOOL rejected;
    BOOL listedNumberUnavailable;
} NPBindingRead;
typedef struct {
    BOOL enabled, completed;
    uint32_t number;
    int32_t pid;
    unsigned phase;
    double began, last, elapsed[7];
} NPBindingTiming;
static NPBindingTiming bindingTimingBegin(uint32_t number,int32_t pid) {
    NPBindingTiming timing={.enabled=getenv("NP_SPACES_LAUNCH_TRACE")!=NULL,.number=number,.pid=pid};
    if(timing.enabled)timing.began=timing.last=NSProcessInfo.processInfo.systemUptime;
    return timing;
}
static void bindingTimingPhase(NPBindingTiming *timing,unsigned next) {
    if(!timing->enabled)return;
    double now=NSProcessInfo.processInfo.systemUptime;
    timing->elapsed[timing->phase]+=(now-timing->last)*1000;
    timing->phase=next;timing->last=now;
}
static void bindingTimingEnd(NPBindingTiming *timing) {
    if(!timing->enabled)return;
    bindingTimingPhase(timing,timing->phase);
    fprintf(stderr,"{\"event\":\"spacesBindingTiming\",\"window\":%u,\"pid\":%d,\"completed\":%s,\"phase\":%u,\"beganUptime\":%.9f,\"endedUptime\":%.9f,\"durationMS\":%.3f,\"preconditionMS\":%.3f,\"windowListMS\":%.3f,\"identityScanMS\":%.3f,\"minimizedBeforeMS\":%.3f,\"attributeBatchMS\":%.3f,\"minimizedAfterMS\":%.3f,\"returnIdentityMS\":%.3f}\n",
        timing->number,timing->pid,timing->completed?"true":"false",timing->phase,timing->began,timing->last,
        (timing->last-timing->began)*1000,timing->elapsed[0],timing->elapsed[1],timing->elapsed[2],
        timing->elapsed[3],timing->elapsed[4],timing->elapsed[5],timing->elapsed[6]);
}
static void bindingFailure(NPBindingRead *read,uint32_t number,int32_t pid,const char *phase,AXError error,long long first,long long second) {
    if(read) {
        if(error==kAXErrorCannotComplete)read->unavailable=YES;
        else read->rejected=YES;
    }
    if(getenv("NP_SPACES_LAUNCH_TRACE"))
        fprintf(stderr,"{\"event\":\"spacesBindingFailure\",\"window\":%u,\"pid\":%d,\"phase\":\"%s\",\"axError\":%d,\"first\":%lld,\"second\":%lld}\n",
            number,pid,phase,(int)error,first,second);
}
static BOOL bindingAttribute(NPStageBindingValue observed,CFTypeRef expected,
                             BOOL allowTrue,uint32_t number,int32_t pid,const char *phase,NPBindingRead *read) {
    CFTypeRef value=observed.value;
    AXError error=observed.error;
    BOOL valid=error==kAXErrorSuccess && value && (CFEqual(value,expected) || (allowTrue && CFEqual(value,kCFBooleanTrue)));
    if(!valid)bindingFailure(read,number,pid,phase,error,value?(long long)CFGetTypeID(value):0,(long long)allowTrue);
    return valid;
}
static BOOL bindingSubrole(NPStageBindingValue observed,BOOL originalMinimized,uint32_t number,int32_t pid,NPBindingRead *read) {
    CFTypeRef value=observed.value;
    AXError error=observed.error;
    BOOL standard=error==kAXErrorSuccess && value && CFEqual(value,kAXStandardWindowSubrole);
    BOOL knownMinimized=error==kAXErrorSuccess && value &&
        (CFEqual(value,kAXUnknownSubrole) || CFEqual(value,kAXDialogSubrole));
    BOOL valid=standard || (originalMinimized && knownMinimized);
    if(!standard && getenv("NP_SPACES_LAUNCH_TRACE")){
        char actual[128]="unavailable";
        if(value && CFGetTypeID(value)==CFStringGetTypeID()){
            BOOL constant=CFStringGetCString(value,actual,sizeof(actual),kCFStringEncodingUTF8) && !strncmp(actual,"AX",2);
            for(size_t i=0;constant && actual[i];i++)constant=(actual[i]>='A'&&actual[i]<='Z')||(actual[i]>='a'&&actual[i]<='z')||(actual[i]>='0'&&actual[i]<='9')||actual[i]=='_';
            if(!constant)snprintf(actual,sizeof(actual),"nonconstant");
        }
        fprintf(stderr,"{\"event\":\"spacesMinimizedSubrole\",\"window\":%u,\"pid\":%d,\"axError\":%d,\"subrole\":\"%s\",\"originalMinimized\":%s,\"accepted\":%s}\n",
            number,pid,(int)error,actual,originalMinimized?"true":"false",valid?"true":"false");
    }
    if(!valid)bindingFailure(read,number,pid,"subrole",error,value?(long long)CFGetTypeID(value):0,originalMinimized);
    return valid;
}
static AXUIElementRef boundWindowWithOrigin(uint32_t n,int32_t pid,uint64_t started,AXUIElementRef retainedOffscreen,BOOL allowMinimized,BOOL standardBeforeMinimizing,NPBindingRead *read) {
    NPBindingTiming timing __attribute__((cleanup(bindingTimingEnd)))=bindingTimingBegin(n,pid);
    if (!n || !started || birth(pid)!=started || !AXIsProcessTrusted()) {
        bindingFailure(read,n,pid,"process-precondition",kAXErrorSuccess,0,0);return NULL;
    }
    static AXNumber number; static dispatch_once_t once;
    dispatch_once(&once,^{number=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");});
    if (!number) {bindingFailure(read,n,pid,"window-number-symbol",kAXErrorNotImplemented,0,0);return NULL;}
    bindingTimingPhase(&timing,1);
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    CFArrayRef windows=NULL; CFIndex count=0;
    AXError error=app?AXUIElementSetMessagingTimeout(app,0.15f):kAXErrorInvalidUIElement;
    const char *phase="app-timeout";
    if(error==kAXErrorSuccess){phase="window-count";error=AXUIElementGetAttributeValueCount(app,kAXWindowsAttribute,&count);}
    BOOL enumerated=error==kAXErrorSuccess && count>=0 && count<=96;
    if(enumerated && count){
        phase="window-list";error=AXUIElementCopyAttributeValues(app,kAXWindowsAttribute,0,count,&windows);
        enumerated=error==kAXErrorSuccess && windows && CFGetTypeID(windows)==CFArrayGetTypeID() && CFArrayGetCount(windows)==count;
    }
    if(!enumerated){
        bindingFailure(read,n,pid,phase,error,(long long)count,windows?(long long)CFGetTypeID(windows):0);
        if(app)CFRelease(app);if(windows)CFRelease(windows);return NULL;
    }
    AXUIElementRef found=NULL;
    BOOL complete=YES;
    bindingTimingPhase(&timing,2);
    for(CFIndex j=0;j<count;j++){
        AXUIElementRef item=(AXUIElementRef)CFArrayGetValueAtIndex(windows,j);
        CGWindowID id=0;pid_t owner=0;
        phase="listed-window-type";error=kAXErrorSuccess;
        BOOL valid=item && CFGetTypeID(item)==AXUIElementGetTypeID();
        if(valid){phase="listed-window-pid";error=AXUIElementGetPid(item,&owner);valid=error==kAXErrorSuccess && owner==pid;}
        BOOL verifiedOriginalOnMissingNumber=NO;
        if(valid){
            phase="listed-window-number";error=number(item,&id);valid=error==kAXErrorSuccess;
            if(error==kAXErrorIllegalArgument && id==0 && read && !read->listedNumberUnavailable && retainedOffscreen &&
               retainedOffscreen==read->original && !allowMinimized) {
                // This list item has the original PID, but no window number. Only a
                // separately identified retained receiver can qualify the failed
                // scan for a fresh observation. It cannot complete this scan.
                pid_t originalPID=0;CGWindowID originalNumber=0;
                AXError ownerError=AXUIElementGetPid(retainedOffscreen,&originalPID);
                BOOL numberAttempted=ownerError==kAXErrorSuccess && originalPID==pid;
                AXError originalError=numberAttempted ? number(retainedOffscreen,&originalNumber) : kAXErrorSuccess;
                uint64_t closingBirth=birth(pid);
                verifiedOriginalOnMissingNumber=numberAttempted && originalError==kAXErrorSuccess &&
                    originalNumber==n && closingBirth==started;
                if(getenv("NP_SPACES_LAUNCH_TRACE"))
                    fprintf(stderr,"{\"event\":\"spacesListedWindowNumberFailure\",\"pid\":%d,\"birth\":%llu,\"window\":%u,\"index\":%ld,\"listedIsOriginal\":%s,\"listedNumberError\":%d,\"retainedPIDError\":%d,\"retainedPID\":%d,\"retainedNumberAttempted\":%s,\"retainedNumberError\":%d,\"retainedNumber\":%u,\"closingBirth\":%llu}\n",
                        pid,(unsigned long long)started,n,(long)j,CFEqual(item,retainedOffscreen)?"true":"false",(int)error,
                        (int)ownerError,originalPID,numberAttempted?"true":"false",(int)originalError,originalNumber,(unsigned long long)closingBirth);
            }
        }
        if(!valid){
            bindingFailure(verifiedOriginalOnMissingNumber?NULL:read,n,pid,phase,error,(long long)j,(long long)id);
            complete=NO;
            if(!verifiedOriginalOnMissingNumber)break;
            // Keep looking for an observed replacement or a second failed item
            // in this same list. Either rules out a one-item resample.
            read->listedNumberUnavailable=YES;
            continue;
        }
        if(id!=n)continue;
        if(found && !CFEqual(found,item)){
            bindingFailure(read,n,pid,"conflicting-target",kAXErrorSuccess,(long long)j,0);complete=NO;break;
        }
        // A positive replacement must win over a later unavailable attribute or
        // list entry, including while the original window is back onscreen.
        if(read && read->original && !CFEqual(read->original,item)) {
            bindingFailure(read,n,pid,"original-conflict",kAXErrorSuccess,(long long)j,0);complete=NO;break;
        }
        found=item;
    }
    if(!complete)found=NULL;
    else if(retainedOffscreen){
        // An ordinary window may leave AXWindows on a private Space. It must still
        // answer for the previously retained object, same PID/CGID and same lifetime.
        // Reject conflicting entries, partial lists and missing attributes.
        if(found && !CFEqual(found,retainedOffscreen)){
            bindingFailure(read,n,pid,"retained-conflict",kAXErrorSuccess,0,0);found=NULL;
        }else{
            CGWindowID id=0;pid_t owner=0;
            phase="retained-pid";error=AXUIElementGetPid(retainedOffscreen,&owner);
            BOOL valid=error==kAXErrorSuccess && owner==pid;
            if(valid){phase="retained-number";error=number(retainedOffscreen,&id);valid=error==kAXErrorSuccess && id==n;}
            if(!valid)bindingFailure(read,n,pid,phase,error,(long long)owner,(long long)id);
            found=valid?retainedOffscreen:NULL;
        }
    }else if(!found){
        bindingFailure(read,n,pid,"target-not-listed",kAXErrorSuccess,(long long)count,(long long)allowMinimized);
    }
    if(found){
        bindingTimingPhase(&timing,3);
        error=AXUIElementSetMessagingTimeout(found,0.15f);
        if(error!=kAXErrorSuccess)bindingFailure(read,n,pid,"window-timeout",error,0,0);
        // Only an already retained, previously standard window may use the
        // system's observed minimized subrole while AXMinimized is truly set.
        // A newly enumerated unknown/dialog window never obtains this origin.
        BOOL originalMinimized=error==kAXErrorSuccess && standardBeforeMinimizing && allowMinimized && np_stage_is_minimized(found)==1;
        bindingTimingPhase(&timing,4);
        const void *names[]={kAXRoleAttribute,kAXSubroleAttribute,kAXMinimizedAttribute,CFSTR("AXFullScreen")};
        CFArrayRef attributes=CFArrayCreate(NULL,names,4,&kCFTypeArrayCallBacks),values=NULL;
        // A failed timeout setup cannot authorize an unbounded native query.
        // Preserve its known failure for every field without another AX read.
        AXError batch=error;
        if(batch==kAXErrorSuccess)
            batch=attributes?AXUIElementCopyMultipleAttributeValues(found,attributes,0,&values):kAXErrorFailure;
        // options=0 retains each position's error. Evaluate all four positions:
        // a timeout in one must not conceal another attribute's positive denial.
        BOOL role=bindingAttribute(np_stage_binding_value(values,batch,0,CFStringGetTypeID()),kAXWindowRole,NO,n,pid,"role",read);
        BOOL subrole=bindingSubrole(np_stage_binding_value(values,batch,1,CFStringGetTypeID()),originalMinimized,n,pid,read);
        BOOL minimized=bindingAttribute(np_stage_binding_value(values,batch,2,CFBooleanGetTypeID()),kCFBooleanFalse,allowMinimized,n,pid,"minimized",read);
        BOOL notFull=bindingAttribute(np_stage_binding_value(values,batch,3,CFBooleanGetTypeID()),kCFBooleanFalse,NO,n,pid,"full-screen",read);
        BOOL ordinary=error==kAXErrorSuccess && role && subrole && minimized;
        if(values)CFRelease(values);if(attributes)CFRelease(attributes);
        bindingTimingPhase(&timing,5);
        if(originalMinimized) {
            int32_t minimized=np_stage_is_minimized(found);
            if(minimized!=1) {
                bindingFailure(read,n,pid,"changed-minimized",minimized==kAXErrorCannotComplete?kAXErrorCannotComplete:kAXErrorSuccess,minimized,0);
                ordinary=NO;
            }
        }
        bindingTimingPhase(&timing,6);
        uint64_t currentBirth=birth(pid);
        if(currentBirth!=started)bindingFailure(read,n,pid,"changed-birth",kAXErrorSuccess,(long long)started,(long long)currentBirth);
        if(ordinary && notFull && currentBirth==started)CFRetain(found);else found=NULL;
    }
    if(windows)CFRelease(windows);
    CFRelease(app);timing.completed=found!=NULL;return found;
}
static AXUIElementRef boundWindow(uint32_t n,int32_t pid,uint64_t started,AXUIElementRef retainedOffscreen,BOOL allowMinimized) {
    return boundWindowWithOrigin(n,pid,started,retainedOffscreen,allowMinimized,NO,NULL);
}
void *np_stage_bind(uint32_t n,int32_t pid,uint64_t started) { return (void *)boundWindow(n,pid,started,NULL,NO); }
int32_t np_stage_check_bound(void *handle,uint32_t n,int32_t pid,uint64_t started,uint32_t onScreen) {
    if (!handle || onScreen>1) return 0;
    AXUIElementRef current=boundWindow(n,pid,started,onScreen?NULL:(AXUIElementRef)handle,NO);
    if (!current) return 0;
    BOOL ok=CFEqual((CFTypeRef)handle,current); CFRelease(current);return ok;
}
int32_t np_stage_check_bound_minimized(void *handle,uint32_t n,int32_t pid,uint64_t started,uint32_t onScreen) {
    if (!handle || onScreen>1) return 0;
    AXUIElementRef current=boundWindowWithOrigin(n,pid,started,onScreen?NULL:(AXUIElementRef)handle,YES,YES,NULL);
    if (!current) return 0;
    BOOL ok=CFEqual((CFTypeRef)handle,current);CFRelease(current);return ok;
}
int32_t np_stage_check_bound_status(void *handle,uint32_t n,int32_t pid,uint64_t started,uint32_t onScreen,uint32_t allowMinimized) {
    if(!handle || onScreen>1 || allowMinimized>1)return 0;
    NPBindingRead read={.original=(AXUIElementRef)handle};
    AXUIElementRef current=boundWindowWithOrigin(n,pid,started,onScreen?NULL:(AXUIElementRef)handle,
        allowMinimized==1,allowMinimized==1,&read);
    if(!current) {
        // Missing transport evidence never overrides an observed replacement,
        // invalid attribute or changed process. Boolean writer checks stay separate.
        return np_stage_binding_failure_status(birth(pid)==started,read.rejected,read.unavailable,read.listedNumberUnavailable);
    }
    BOOL ok=CFEqual((CFTypeRef)handle,current);CFRelease(current);return ok?1:0;
}
int32_t np_stage_adopt_minimized(void *handle,uint32_t n,int32_t pid,uint64_t started) {
    return np_stage_check_bound_minimized(handle,n,pid,started,0)==1 && np_stage_is_minimized(handle)==1;
}
typedef struct {
    AXUIElementRef original;
    uint32_t number;
    int32_t pid, connection;
    uint64_t started, target, other;
    unsigned samples;
    const char *phase;
} NPMinimizedSurfaceContext;
static int minimizedSurfaceMatches(int32_t connection,uint64_t space,uint32_t number) {
    uint64_t members[8192];
    int count=np_stage_occupants(connection,space,members,8192), matches=0;
    if(count<0)return -1;
    for(int i=0;i<count;i++)if(members[i]==number)matches++;
    return matches;
}
int32_t np_stage_original_ax_frame(void *handle,double rect[4]) {
    if(!handle || !rect)return 0;
    AXUIElementRef original=(AXUIElementRef)handle;
    CFTypeRef position=NULL,size=NULL;
    AXError p=AXUIElementCopyAttributeValue(original,kAXPositionAttribute,&position);
    AXError s=AXUIElementCopyAttributeValue(original,kAXSizeAttribute,&size);
    CGPoint origin=CGPointZero;CGSize dimensions=CGSizeZero;
    BOOL geometry=p==kAXErrorSuccess && s==kAXErrorSuccess && position && size &&
        CFGetTypeID(position)==AXValueGetTypeID() && CFGetTypeID(size)==AXValueGetTypeID() &&
        AXValueGetType(position)==kAXValueCGPointType && AXValueGetType(size)==kAXValueCGSizeType &&
        AXValueGetValue(position,kAXValueCGPointType,&origin) && AXValueGetValue(size,kAXValueCGSizeType,&dimensions);
    if(position)CFRelease(position);if(size)CFRelease(size);
    if(!geometry)return p==kAXErrorCannotComplete || s==kAXErrorCannotComplete ? kAXErrorCannotComplete : 0;
    rect[0]=origin.x;rect[1]=origin.y;rect[2]=dimensions.width;rect[3]=dimensions.height;
    return 1;
}
static bool readMinimizedSurfaceSample(void *opaque,NPStageMinimizedSurfaceSample *sample) {
    NPMinimizedSurfaceContext *context=opaque;
    context->samples++;
    context->phase="original-binding";
    sample->birth_before=birth(context->pid);
    sample->original_binding=np_stage_check_bound_minimized((void *)context->original,context->number,
        context->pid,context->started,0)==1;
    if(!sample->original_binding)return false;
    context->phase="original-ax-geometry";
    static AXNumber number;static dispatch_once_t once;
    dispatch_once(&once,^{number=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");});
    pid_t pid=0;CGWindowID window=0;
    if(!number || AXUIElementGetPid(context->original,&pid)!=kAXErrorSuccess ||
       number(context->original,&window)!=kAXErrorSuccess)return false;
    sample->ax_pid=pid;sample->ax_number=window;
    sample->minimized_before=np_stage_is_minimized((void *)context->original);
    if(np_stage_original_ax_frame(context->original,sample->rect)!=1)return false;
    context->phase="empty-description-and-onscreen";
    NPStageWindow row={0};sample->description=np_stage_window(context->number,&row);
    sample->onscreen=screenContains(context->number);
    context->phase="exclusive-membership";
    uint64_t memberships[2]={0};
    sample->forward_count=np_stage_membership(context->connection,context->number,memberships,2);
    sample->forward=memberships[0];
    sample->target_matches=minimizedSurfaceMatches(context->connection,context->target,context->number);
    sample->other_matches=context->other?minimizedSurfaceMatches(context->connection,context->other,context->number):0;
    context->phase="closing-original-identity";
    sample->minimized_after=np_stage_is_minimized((void *)context->original);
    sample->birth_after=birth(context->pid);
    pid_t finalPID=0;CGWindowID finalNumber=0;
    return same(context->connection) && AXUIElementGetPid(context->original,&finalPID)==kAXErrorSuccess &&
        number(context->original,&finalNumber)==kAXErrorSuccess && finalPID==pid && finalNumber==window;
}
int32_t np_stage_minimized_surface(void *handle,uint32_t n,int32_t pid,uint64_t started,
    int32_t connection,uint64_t target,uint64_t other,double rect[4]) {
    @autoreleasepool { @try {
        if(!handle || !same(connection) || !target || target==other)return 0;
        NPMinimizedSurfaceContext context={.original=(AXUIElementRef)handle,.number=n,.pid=pid,
            .connection=connection,.started=started,.target=target,.other=other,.phase="arguments"};
        BOOL confirmed=np_stage_read_minimized_surface(n,pid,started,target,&context,readMinimizedSurfaceSample,rect);
        if(getenv("NP_SPACES_LAUNCH_TRACE"))
            fprintf(stderr,"{\"event\":\"spacesMinimizedSurface\",\"window\":%u,\"pid\":%d,\"target\":%llu,\"other\":%llu,\"confirmed\":%s,\"samples\":%u,\"phase\":\"%s\"}\n",
                n,pid,(unsigned long long)target,(unsigned long long)other,confirmed?"true":"false",context.samples,context.phase);
        return confirmed?1:0;
    } @catch(NSException *e) { return 0; } }
}
int32_t np_stage_is_minimized(void *handle) {
    if (!handle) return -1;
    CFTypeRef value=NULL;
    AXError result=AXUIElementCopyAttributeValue((AXUIElementRef)handle,kAXMinimizedAttribute,&value);
    int32_t state=result==kAXErrorSuccess && value && CFGetTypeID(value)==CFBooleanGetTypeID()
        ? (CFEqual(value,kCFBooleanTrue)?1:0) : -1;
    if(state<0 && getenv("NP_SPACES_LAUNCH_TRACE")) {
        // Observe the retained object, not a reconstructed AX writer. Keep a
        // timeout/invalid object/unsupported attribute distinct in diagnostics;
        // none is equivalent to a positive AXMinimized=false read.
        pid_t owner=0;CGWindowID id=0;
        AXError ownerRead=AXUIElementGetPid((AXUIElementRef)handle,&owner);
        static AXNumber number;static dispatch_once_t once;
        dispatch_once(&once,^{number=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");});
        // Do not spend another messaging timeout purely to log an app that has
        // just stopped answering. Rust's paired fault already records the exact
        // original lease's CGID/PID; a diagnostic read must not consume its budget.
        BOOL numberAttempted=result!=kAXErrorCannotComplete;
        char windowText[32]="null",errorText[32]="null";
        if(numberAttempted){
            AXError numberRead=number?number((AXUIElementRef)handle,&id):kAXErrorNotImplemented;
            snprintf(windowText,sizeof(windowText),"%u",(unsigned)id);
            snprintf(errorText,sizeof(errorText),"%d",(int)numberRead);
        }
        fprintf(stderr,"{\"event\":\"spacesMinimizedReadFailure\",\"axError\":%d,\"valuePresent\":%s,\"valueType\":%lu,\"booleanValue\":%s,\"retainedPID\":%d,\"pidRead\":%d,\"retainedWindow\":%s,\"windowRead\":%s,\"windowReadAttempted\":%s}\n",
            (int)result,value?"true":"false",value?(unsigned long)CFGetTypeID(value):0UL,value&&CFGetTypeID(value)==CFBooleanGetTypeID()?"true":"false",
            (int)owner,(int)ownerRead,windowText,errorText,numberAttempted?"true":"false");
    }
    if(value)CFRelease(value);
    // Preserve this specific unavailable transport observation for the original
    // witness's bounded health reread. Positive true and every other error remain
    // distinct; no caller may interpret an AX error as false.
    return state<0 && result==kAXErrorCannotComplete ? (int32_t)result : state;
}
void np_stage_release(void *handle) { if (handle) CFRelease((CFTypeRef)handle); }
#include "owner-visibility-return.inc"
#include "launch-panel.inc"
// Keep the exact AX object as well as its CG identity. A positively empty
// AXFocusedWindow on the original application has no receiver to preserve.
static void *minimizedFocusObservation(uint32_t n,int32_t pid,uint64_t started,NPOriginalOwnerReturn *postUnhide,int32_t *readError) {
    @autoreleasepool {
        pid_t front=0;uint64_t generation=0;uint32_t window=0;AXUIElementRef receiver=NULL;
        if(!n || pid<=1 || !started || birth(pid)!=started)return NULL;
        if(!readFocusObservation(&front,&generation,&window,&receiver,NULL,readError,YES,postUnhide)) {
            if(getenv("NP_SPACES_LAUNCH_TRACE")) {
                pid_t current=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
                fprintf(stderr,"{\"event\":\"spacesMinimizedFocusUnavailable\",\"targetWindow\":%u,\"targetPID\":%d,\"targetBirth\":%llu,\"targetBirthAfter\":%llu,\"frontPIDAfter\":%d,\"frontBirthAfter\":%llu}\n",
                    n,pid,(unsigned long long)started,(unsigned long long)birth(pid),current,(unsigned long long)birth(current));
            }
            return NULL;
        }
        BOOL valid=receiver && front!=getpid() && window!=n;
        if(valid && window) {
            NPStageWindow row={0};
            valid=np_stage_window(window,&row)==1 && row.pid==front && row.birth==generation &&
                row.onboard==1 && row.layer_zero==1 && np_stage_is_minimized((void *)receiver)==0;
        } else if(valid) {
            // readFocusObservation returns a non-window object only for a
            // positively verified system Finder desktop.
            valid=front!=pid;
        }
        valid=valid && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==front &&
            birth(front)==generation && birth(pid)==started;
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesMinimizedFocus\",\"targetWindow\":%u,\"targetPID\":%d,\"targetBirth\":%llu,\"frontPID\":%d,\"frontBirth\":%llu,\"focusWindow\":%u,\"hasReceiver\":%s,\"accepted\":%s}\n",
            n,pid,(unsigned long long)started,front,(unsigned long long)generation,window,
            receiver?"true":"false",valid?"true":"false");
        if(!valid){if(receiver)CFRelease(receiver);return NULL;}
        return (void *)CFBridgingRetain(@[@(front),@(generation),@(window),CFBridgingRelease(receiver)]);
    }
}
void *np_stage_minimized_focus(uint32_t n,int32_t pid,uint64_t started) {
    return minimizedFocusObservation(n,pid,started,nil,NULL);
}
int32_t np_stage_confirm_minimized_focus(void *focus,uint32_t n,int32_t pid,uint64_t started) {
    if(focus&&[(__bridge id)focus isKindOfClass:NPRetainedOwnerFocus.class]){
        NPRetainedOwnerFocus *proof=(__bridge NPRetainedOwnerFocus *)focus;
        NPOriginalOwnerReturn *source=proof->source;
        // The original visibility debt was settled at home. A subsequent
        // self-hide or reactivation changes that result before move/clear.
        if(n!=source->request.window||pid!=source->request.pid||started!=source->request.birth||
           source->application.processIdentifier!=pid||source->application.terminated||
           source->application.active||source->application.hidden)return 0;
        AXUIElementRef app=(__bridge AXUIElementRef)source->applicationAX;
        if(!ownerScopeMatches(source->scope,app,(__bridge AXUIElementRef)source->originalAX,NO,YES)||
           !ownerAXHiddenMatches(app,pid,NO)||source->application.hidden||source->application.active||
           originalOwnerProcess(pid,started)!=1)return ownerScopeRejected(n,"returned-owner-visibility",0);
        focus=(__bridge void *)proof->receiver;
    }
    if(!focus)return 0;
    void *current=np_stage_minimized_focus(n,pid,started);
    if(!current)return 0;
    BOOL same=CFEqual((CFTypeRef)focus,(CFTypeRef)current);
    CFRelease((CFTypeRef)current);return same?1:0;
}
int32_t np_stage_clear_minimized(void *handle,uint32_t n,int32_t pid,uint64_t started,void *focus,
    const void *authority,int32_t (*allowed)(const void *)) {
    if(!handle || np_stage_adopt_minimized(handle,n,pid,started)!=1 ||
        !np_stage_confirm_minimized_focus(focus,n,pid,started) || !authority || !allowed || !allowed(authority))return 0;
    return AXUIElementSetAttributeValue((AXUIElementRef)handle,kAXMinimizedAttribute,kCFBooleanFalse)
        ==kAXErrorSuccess ? 1 : -1;
}
// These five physical event counters carry no keycodes, pointer coordinates or text.
void np_stage_input_counts(uint32_t counts[5]) {
    const CGEventType types[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
    for(unsigned i=0;i<5;i++) counts[i]=CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,types[i]);
}
static BOOL siblingInputUnchanged(const NPStageSiblingScope *s) {
    uint32_t counts[5]; np_stage_input_counts(counts);
    return memcmp(s->hid,counts,sizeof(counts))==0;
}
// Return 1 for the actual original visible receiver, 2 for its exact hidden
// sibling and 0 for every other focus, missing observation or changed input.
int32_t np_stage_sibling_focus(void *focus,void *target,void *sibling,const NPStageSiblingScope *s) {
    @autoreleasepool {
        if(!s || !focus || !target || !sibling || s->target==s->receiver || s->pid<=1 || !s->birth ||
           CFEqual(target,sibling) || !siblingInputUnchanged(s))return 0;
        NSArray *saved=(__bridge NSArray *)focus;
        if(saved.count!=4 || [saved[0] intValue]!=s->pid || [saved[1] unsignedLongLongValue]!=s->birth ||
           [saved[2] unsignedIntValue]!=s->receiver || !CFEqual((__bridge CFTypeRef)saved[3],sibling))return 0;
        pid_t front=0;uint64_t ownerBirth=0;uint32_t n=0;AXUIElementRef actual=NULL;
        BOOL ok=readFocusObservation(&front,&ownerBirth,&n,&actual,NULL,NULL,YES,nil);
        int disposition=0;
        if(ok && actual && front==s->pid && ownerBirth==s->birth && siblingInputUnchanged(s)) {
            if(n==s->receiver && CFEqual(actual,sibling))disposition=1;
            else if(n==s->target && CFEqual(actual,target))disposition=2;
        }
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesMinimizedSiblingFocus\",\"uptime\":%.9f,\"pid\":%d,\"birth\":%llu,\"original\":%u,\"sibling\":%u,\"frontPID\":%d,\"frontBirth\":%llu,\"actualFocus\":%u,\"disposition\":%d}\n",
            NSProcessInfo.processInfo.systemUptime,s->pid,(unsigned long long)s->birth,s->target,s->receiver,front,(unsigned long long)ownerBirth,n,disposition);
        if(actual)CFRelease(actual);
        return disposition;
    }
}
static BOOL matchesSiblingSurface(const NPStageSiblingScope *s,void *handle,BOOL isReceiver) {
    uint32_t n=isReceiver?s->receiver:s->target;
    uint64_t where=isReceiver?s->home:s->hidden,other=isReceiver?s->hidden:s->home,spaces[2];
    const double *rect=isReceiver?s->receiver_rect:s->target_rect;
    NPStageWindow row={0};
    if(np_stage_check_bound_status(handle,n,s->pid,s->birth,isReceiver,isReceiver?0:1)!=1 ||
       np_stage_is_minimized(handle)!=0 ||
       np_stage_window(n,&row)!=1 || row.number!=n || row.pid!=s->pid || row.birth!=s->birth ||
       row.layer_zero!=1 || row.onboard!=isReceiver || np_stage_membership(s->connection,n,spaces,2)!=1 ||
       spaces[0]!=where || minimizedSurfaceMatches(s->connection,where,n)!=1 ||
       minimizedSurfaceMatches(s->connection,other,n)!=0)return NO;
    for(int i=0;i<4;i++)if(!isfinite(rect[i]) || rect[i]!=row.rect[i])return NO;
    return YES;
}
static int32_t rejectSiblingRaise(const NPStageSiblingScope *s,const char *phase,AXError error) {
    if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
        "{\"event\":\"spacesMinimizedSiblingRaiseRefused\",\"uptime\":%.9f,\"pid\":%d,\"birth\":%llu,\"original\":%u,\"sibling\":%u,\"phase\":\"%s\",\"axError\":%d}\n",
        NSProcessInfo.processInfo.systemUptime,s->pid,(unsigned long long)s->birth,s->target,s->receiver,phase,error);
    return 0;
}
int32_t np_stage_return_sibling_focus(void *focus,void *target,void *sibling,const NPStageSiblingScope *s,
    const void *authority,int32_t (*allowed)(const void *)) {
    @autoreleasepool {
        if(!authority || !allowed || !s || !s->home || !s->hidden || s->home==s->hidden ||
           !allowed(authority) || np_stage_sibling_focus(focus,target,sibling,s)!=2)return 0;
        CFArrayRef actions=NULL;
        AXError advertised=AXUIElementCopyActionNames((AXUIElementRef)sibling,&actions);
        BOOL canRaise=advertised==kAXErrorSuccess && actions && CFArrayContainsValue(actions,
            CFRangeMake(0,CFArrayGetCount(actions)),kAXRaiseAction);
        if(actions)CFRelease(actions);
        if(!canRaise)return rejectSiblingRaise(s,"advertised-action",advertised);
        if(!matchesSiblingSurface(s,target,NO))return rejectSiblingRaise(s,"hidden-original",kAXErrorSuccess);
        if(!matchesSiblingSurface(s,sibling,YES))return rejectSiblingRaise(s,"visible-receiver",kAXErrorSuccess);
        if(np_stage_sibling_focus(focus,target,sibling,s)!=2)return rejectSiblingRaise(s,"original-focus",kAXErrorSuccess);
        if(!allowed(authority) || !siblingInputUnchanged(s) ||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=s->pid || birth(s->pid)!=s->birth)
            return rejectSiblingRaise(s,"original-authority",kAXErrorSuccess);
        AXError result=AXUIElementPerformAction((AXUIElementRef)sibling,kAXRaiseAction);
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesMinimizedSiblingRaise\",\"uptime\":%.9f,\"pid\":%d,\"birth\":%llu,\"original\":%u,\"sibling\":%u,\"axError\":%d}\n",
            NSProcessInfo.processInfo.systemUptime,s->pid,(unsigned long long)s->birth,s->target,s->receiver,result);
        return result==kAXErrorSuccess?1:-1;
    }
}
#include "installed-fixture.inc"
