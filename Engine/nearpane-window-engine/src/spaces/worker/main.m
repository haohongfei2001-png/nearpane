// The same Rust Spaces engine owns its WindowServer connection and live AX leases
// here. Losing the Host channel enters release-only cleanup, never a new writer.
#import "nearpane_spaces_worker.h"
#import "../platform.h"
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <libproc.h>
#import <Security/Security.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/stat.h>
#include <unistd.h>

_Static_assert(sizeof(NPSpacesWorkerRequest)==264,"Spaces worker request ABI");
_Static_assert(sizeof(NPSpacesSiblingWorkerRequest)==520,"Spaces original sibling ticket ABI");
_Static_assert(sizeof(NPSpacesWorkerReply)==144,"Spaces worker reply ABI");
static uint64_t engine;
static pid_t parentPID;
static uint64_t parentBirth;
static uint64_t workerBirth;
static NSString *lifecycleNonce;
static int parentWatch=-1;
static NSMutableSet<NSNumber *> *pending;
static NSMutableSet<NSNumber *> *activityPending;
static id operationActivity;

static BOOL needsOperationActivity(uint32_t operation) {
    switch(operation) {
        case NP_HIDE:case NP_SHOW:case NP_RESTORE:case NP_TRIAL:
        case NP_LAUNCH:case NP_CLEAN_LAUNCH:case NP_RELEASE_SPACES:case NP_HIDE_MINIMIZED:
            return YES;
        default:return NO;
    }
}
static void beginOperationActivity(void) {
    // Only serve() owns this state. Native work continues on the Rust/AppKit
    // threads between submit and terminal poll: a packet-local activity would
    // end too early. Preserve the short double-read intervals without preventing
    // idle system sleep or disabling App Nap for this idle helper.
    if(!operationActivity)operationActivity=[[NSProcessInfo processInfo]
        beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical
        reason:@"Completing a window scheduling operation"];
}
static void endOperationActivityIfIdle(void) {
    if(activityPending.count || !operationActivity)return;
    id activity=operationActivity;operationActivity=nil;
    [[NSProcessInfo processInfo] endActivity:activity];
}
static void completedTicket(NSNumber *ticket) {
    [pending removeObject:ticket];[activityPending removeObject:ticket];
}

static uint64_t processBirth(pid_t pid) {
    struct proc_bsdinfo row={0};
    return pid>1 && proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&row,sizeof(row))==(int)sizeof(row) &&
        row.pbi_uid==getuid() && row.pbi_start_tvsec && row.pbi_start_tvusec<1000000
        ? row.pbi_start_tvsec*1000000+row.pbi_start_tvusec : 0;
}
static void record(const char *phase,uint32_t transport,const NPReceipt *receipt) {
    BOOL terminal=engine==0 && (!strcmp(phase,"released") || !strcmp(phase,"closed"));
    fprintf(stderr,"{\"event\":\"spacesWorker\",\"phase\":\"%s\",\"pid\":%d,\"parentPID\":%d,\"birth\":%llu,\"parentBirth\":%llu,\"lifecycleNonce\":\"%s\",\"engineDestroyed\":%s,\"pendingDrained\":%s,\"transport\":%u,\"status\":%u,\"detail\":%u,\"flags\":%u,\"owned\":%u}\n",
        phase,getpid(),parentPID,(unsigned long long)workerBirth,(unsigned long long)parentBirth,lifecycleNonce.UTF8String,
        terminal?"true":"false",pending.count==0?"true":"false",transport,receipt?receipt->status:0,receipt?receipt->detail:0,receipt?receipt->flags:0,receipt?receipt->owned:0);
    fflush(stderr);
    if(terminal && fsync(STDERR_FILENO)!=0) {
        // Leave a nonterminal last line if the private receipt could not be made durable.
        fprintf(stderr,"{\"event\":\"spacesWorker\",\"phase\":\"terminal-log-sync-failed\"}\n");fflush(stderr);
    }
}
static BOOL parentMatches(NSString *rule) {
    SecCodeRef parent=NULL;
    SecRequirementRef requirement=NULL;
    NSDictionary *attributes=@{(__bridge id)kSecGuestAttributePid:@(parentPID)};
    BOOL trusted=SecRequirementCreateWithString((__bridge CFStringRef)rule,0,&requirement)==errSecSuccess &&
        SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)attributes,0,&parent)==errSecSuccess &&
        SecCodeCheckValidity(parent,kSecCSStrictValidate,requirement)==errSecSuccess;
    if(parent)CFRelease(parent);
    if(requirement)CFRelease(requirement);
    return trusted;
}

static BOOL profileOwnsWorker(NSString *own,NSString *log,NSString *nonce) {
    NSString *name=[NSString stringWithFormat:@"spaces-worker-%@.jsonl",nonce];
    NSString *relative=@"Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine";
    return [log.lastPathComponent isEqual:name] &&
        [own isEqual:[log.stringByDeletingLastPathComponent stringByAppendingPathComponent:relative]];
}

static BOOL releaseParentMatches(NSDictionary *metadata) {
    id abi=metadata[@"NearpaneStageEngineABI"];
    return abi && CFGetTypeID((__bridge CFTypeRef)abi)==CFNumberGetTypeID() && [metadata[@"CFBundleIdentifier"] isEqual:@"com.holdsnow.nearpane.alpha"] &&
        [metadata[@"NearpaneReleasePreset"] isEqual:@NP_R4_RELEASE_VERSION] &&
        [metadata[@"CFBundleShortVersionString"] isEqual:@NP_R4_RELEASE_VERSION] &&
        [metadata[@"CFBundleVersion"] isEqual:@NP_R4_RELEASE_BUILD] &&
        [abi isEqual:@(NP_ENGINE_ABI)];
}

static NSString *hostBundlePath(NSString *host) {
    NSString *root=host.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    if(!host.isAbsolutePath || ![root.pathExtension.lowercaseString isEqual:@"app"] ||
       [host.pathComponents containsObject:@"."] || [host.pathComponents containsObject:@".."] ||
       ![host isEqual:[root stringByAppendingPathComponent:@"Contents/MacOS/NearpaneHost"]])return nil;
    return root;
}

static BOOL workerLocationMatches(NSString *own,NSString *host) {
    if(![own.lastPathComponent isEqual:@"NearpaneSpacesEngine"] ||
       ![own.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"Helpers"])return NO;
    NSString *contents=own.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    if([host isEqual:[contents stringByAppendingPathComponent:@"MacOS/NearpaneHost"]]) {
        return parentMatches(@"identifier \"com.holdsnow.nearpane.independent-stage-candidate\"");
    }
    NSString *root=hostBundlePath(host);
    if(!root ||
       !parentMatches(@"anchor apple generic and identifier \"com.holdsnow.nearpane.alpha\" and "
                      @"certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"))return NO;
    // The signed parent opened a private log in the same profile as its WAL.
    // No environment variable, command argument or suffix can select another install.
    char diagnostic[PATH_MAX]={0};
    struct stat info={0};
    if(fstat(STDERR_FILENO,&info) || !S_ISREG(info.st_mode) || info.st_uid!=getuid() ||
       info.st_nlink!=1 || (info.st_mode&077) || fcntl(STDERR_FILENO,F_GETPATH,diagnostic)<0)return NO;
    if(!profileOwnsWorker(own,[NSString stringWithUTF8String:diagnostic],lifecycleNonce))return NO;
    // Bind the metadata to this kernel-observed parent, wherever its signed
    // bundle is installed. Foundation may spell /private/tmp as /tmp.
    NSBundle *app=[NSBundle bundleWithPath:root];
    const char *declared=app.executablePath.fileSystemRepresentation;
    char executable[PATH_MAX]={0};
    return declared && realpath(declared,executable) && [host isEqual:@(executable)] && releaseParentMatches(app.infoDictionary);
}

static BOOL privatePipesAndParent(void) {
    struct stat input={0},output={0};
    if(fstat(STDIN_FILENO,&input)||fstat(STDOUT_FILENO,&output)||!S_ISFIFO(input.st_mode)||!S_ISFIFO(output.st_mode))return NO;
    parentPID=getppid();parentBirth=processBirth(parentPID);workerBirth=processBirth(getpid());
    char ownPath[PROC_PIDPATHINFO_MAXSIZE]={0},hostPath[PROC_PIDPATHINFO_MAXSIZE]={0};
    char ownReal[PATH_MAX]={0},hostReal[PATH_MAX]={0};
    if(!parentBirth || !workerBirth || proc_pidpath(getpid(),ownPath,sizeof(ownPath))<=0 ||
       proc_pidpath(parentPID,hostPath,sizeof(hostPath))<=0 || !realpath(ownPath,ownReal) || !realpath(hostPath,hostReal))return NO;
    if(!workerLocationMatches(@(ownReal),@(hostReal)))return NO;
    parentWatch=kqueue();if(parentWatch<0)return NO;
    struct kevent event;EV_SET(&event,(uintptr_t)parentPID,EVFILT_PROC,EV_ADD|EV_ENABLE,NOTE_EXIT|NOTE_EXEC,0,NULL);
    if(kevent(parentWatch,&event,1,NULL,0,NULL)!=0 || getppid()!=parentPID || processBirth(parentPID)!=parentBirth)return NO;
    return YES;
}
static BOOL parentStillOwnsChannel(void) {
    struct kevent event={0};struct timespec now={0};
    int count=kevent(parentWatch,NULL,0,&event,1,&now);
    return count==0 && getppid()==parentPID && processBirth(parentPID)==parentBirth;
}
static BOOL writeReplyWithEndpoint(NPSpacesWorkerReply *reply, const NPMinimizedHandoffEndpoint *endpoint) {
    reply->magic=NP_SW_MAGIC;reply->version=NP_SW_VERSION;reply->size=sizeof(*reply)+(endpoint?sizeof(*endpoint):0);
    if(engine)(void)np_engine_epoch(engine,&reply->epoch);
    uint8_t bytes[sizeof(*reply)+sizeof(NPMinimizedHandoffEndpoint)];
    memcpy(bytes,reply,sizeof(*reply));if(endpoint)memcpy(bytes+sizeof(*reply),endpoint,sizeof(*endpoint));
    size_t offset=0;
    while(offset<reply->size) {
        ssize_t n=write(STDOUT_FILENO,bytes+offset,reply->size-offset);
        if(n>0){offset+=(size_t)n;continue;}
        if(n<0 && errno==EINTR)continue;
        if(n<0 && (errno==EAGAIN || errno==EWOULDBLOCK)) {
            struct pollfd fd={.fd=STDOUT_FILENO,.events=POLLOUT};
            if(poll(&fd,1,1000)>0 && !(fd.revents&(POLLERR|POLLHUP|POLLNVAL)))continue;
        }
        return NO; // EPIPE joins EOF cleanup; it must never kill a Space owner.
    }
    return YES;
}
static BOOL writeReply(NPSpacesWorkerReply *reply) {return writeReplyWithEndpoint(reply,NULL);}
static NPReceipt emptyReceipt(void) {
    return (NPReceipt){.size=sizeof(NPReceipt),.version=NP_ENGINE_ABI};
}
static void consumePending(void) {
    if(activityPending.count)beginOperationActivity();
    while(pending.count) {
        @autoreleasepool {
            for(NSNumber *key in pending.allObjects) {
                NPReceipt result=emptyReceipt();
                uint32_t code=np_engine_poll(engine,key.unsignedLongLongValue,&result);
                if(code!=NP_PENDING)completedTicket(key);
            }
        }
        endOperationActivityIfIdle();
        if(pending.count)[NSThread sleepForTimeInterval:.01];
    }
    endOperationActivityIfIdle();
}
static void releaseAfterChannelLoss(const char *reason) {
    record(reason,NP_OK,NULL);
    (void)np_engine_revoke(engine);
    consumePending();
    unsigned attempts=0;
    for(;;) {
        beginOperationActivity();
        @try {
            // The ABI refuses destroy while a worker, lease or owned Space survives.
            if(np_stage_owner_return_pending()==0&&np_engine_destroy(engine)==NP_OK){engine=0;record("released",NP_OK,NULL);return;}
            @autoreleasepool {
                uint64_t epoch=0,ticket=0;
                uint32_t code=np_engine_epoch(engine,&epoch);
                NPRequest request={.size=sizeof(request),.version=NP_ENGINE_ABI,.backend=NP_SPACES,
                    .operation=NP_RELEASE_SPACES,.timeout_ms=10000,.epoch=epoch};
                [NSUUID.UUID getUUIDBytes:request.intent];
                if(code==NP_OK)code=np_engine_submit(engine,&request,&ticket);
                NPReceipt result=emptyReceipt();
                if(code==NP_OK) {
                    do {code=np_engine_poll(engine,ticket,&result);if(code==NP_PENDING)[NSThread sleepForTimeInterval:.01];}
                    while(code==NP_PENDING);
                }
                if(code==NP_OK && result.status==NP_PASS && result.owned==0 && !(result.flags&NP_OWNED) &&
                   np_stage_owner_return_pending()==0&&np_engine_destroy(engine)==NP_OK){engine=0;record("released",NP_OK,&result);return;}
                // Keep the original engine/AX leases if recovery is unknown. No Corner,
                // new identity lookup, forced exit or fabricated restoration is allowed.
                if(attempts++%15==0)record("release-pending",code,&result);
            }
        } @finally {endOperationActivityIfIdle();}
        // A failed restoration keeps ownership, not a permanent activity.
        [NSThread sleepForTimeInterval:2];
    }
}
static int serve(void) {
    @autoreleasepool {
        pending=[NSMutableSet set];
        activityPending=[NSMutableSet set];
        uint32_t created=np_engine_create_spaces_candidate(&engine);
        record("ready",created,NULL);
        NPSpacesWorkerReply ready={.operation=NP_SW_READY,.transport=created};
        if(!writeReply(&ready)){if(engine)releaseAfterChannelLoss("ready-channel-lost");return 1;}
        if(created!=NP_OK)return 1;
        NPSpacesSiblingWorkerRequest packet={0};
        size_t used=0, needed=sizeof(NPSpacesWorkerRequest);
        const char *ended="host-eof";
        for(;;) {@autoreleasepool {
            if(!parentStillOwnsChannel()){ended="parent-exited-or-execed";break;}
            struct pollfd sources[2]={{.fd=STDIN_FILENO,.events=POLLIN},{.fd=parentWatch,.events=POLLIN}};
            int observed=poll(sources,2,500);
            if(observed<0 && errno==EINTR)continue;
            if(observed<0){ended="channel-poll-failed";break;}
            if(sources[1].revents){ended="parent-exited-or-execed";break;}
            if(!sources[0].revents)continue;
            if(sources[0].revents&(POLLERR|POLLNVAL)){ended="host-channel-failed";break;}
            ssize_t n=read(STDIN_FILENO,(uint8_t *)&packet+used,needed-used);
            if(n<0 && (errno==EINTR || errno==EAGAIN || errno==EWOULDBLOCK))continue;
            if(n<=0){ended=used?"host-eof-partial-packet":"host-eof";break;}
            used+=(size_t)n;if(used<needed)continue;
            NPSpacesWorkerRequest message=packet.command;
            if(!np_spaces_worker_packet_valid(&message)){ended="protocol-rejected";break;}
            if(message.size>used){needed=message.size;continue;}
            used=0;needed=sizeof(NPSpacesWorkerRequest);
            if(message.operation==NP_SW_REVOKE){(void)np_engine_revoke(engine);continue;}
            if(message.operation==NP_SW_CANCEL){(void)np_engine_cancel(engine,message.ticket);continue;}
            NPSpacesWorkerReply response={.operation=message.operation,.serial=message.serial,.ticket=message.ticket,
                .receipt=emptyReceipt()};
            NPMinimizedHandoffEndpoint endpoint={0};
            if(message.operation==NP_SW_SUBMIT || message.operation==NP_SW_SUBMIT_MINIMIZED_SIBLING) {
                BOOL active=needsOperationActivity(message.request.operation);
                if(active)beginOperationActivity();
                if(message.operation==NP_SW_SUBMIT)response.transport=np_engine_submit(engine,&message.request,&response.ticket);
                else if(packet.sibling.operation==NP_HIDE_MINIMIZED){
                    // A repeated original names a singleton. A distinct op14 descriptor
                    // must identify the worker's existing held lease and its parking slot.
                    response.transport=memcmp(&message.request,&packet.sibling,sizeof(NPRequest)) ?
                        np_engine_submit_minimized_with_held_peer(engine,&message.request,&packet.sibling,packet.hid,&response.ticket) :
                        np_engine_submit_minimized_with_original_input(engine,&message.request,packet.hid,&response.ticket);
                } else response.transport=np_engine_submit_minimized_with_sibling(engine,&message.request,&packet.sibling,packet.hid,&response.ticket);
                if(response.transport==NP_OK) {
                    [pending addObject:@(response.ticket)];
                    if(active)[activityPending addObject:@(response.ticket)];
                }
            } else if(message.operation==NP_SW_POLL) {
                response.transport=message.request.operation==NP_HIDE_MINIMIZED
                    ? np_engine_poll_minimized_handoff(engine,message.ticket,&message.request,&response.receipt,&endpoint)
                    : np_engine_poll(engine,message.ticket,&response.receipt);
                if(response.transport!=NP_PENDING)completedTicket(@(message.ticket));
            } else {
                beginOperationActivity();
                response.transport=np_stage_owner_return_pending()==0?np_engine_destroy(engine):NP_BUSY;
                if(response.transport==NP_OK)engine=0;
            }
            if(!writeReplyWithEndpoint(&response,endpoint.kind?&endpoint:NULL)){ended="reply-channel-lost";break;}
            // Cancellation/revoke alone does not complete a ticket. End only
            // after the actual terminal reply, or the channel-loss drain below.
            endOperationActivityIfIdle();
            if(!engine){record("closed",NP_OK,NULL);return 0;}
        }}
        if(engine)releaseAfterChannelLoss(ended);
        endOperationActivityIfIdle();
        return 0;
    }
}
static int protocolSelfTest(NSString *expectedVersion,NSString *expectedBuild) {
    if(!expectedVersion.length || !expectedBuild.length)return 13;
    NPSpacesWorkerRequest p={.magic=NP_SW_MAGIC,.version=NP_SW_VERSION,.size=sizeof(p),.operation=NP_SW_SUBMIT,.serial=1,
        .request={.size=sizeof(NPRequest),.version=NP_ENGINE_ABI,.backend=NP_SPACES}};
    if(!np_spaces_worker_packet_valid(&p))return 1;
    p.request.backend=NP_CORNER;if(np_spaces_worker_packet_valid(&p))return 2;
    p.request.backend=NP_SPACES;p.size--;if(np_spaces_worker_packet_valid(&p))return 3;
    p.size=sizeof(p);p.operation=NP_SW_REVOKE;if(np_spaces_worker_packet_valid(&p))return 4;
    p.serial=0;if(!np_spaces_worker_packet_valid(&p))return 5;
    p.operation=NP_SW_CANCEL;if(np_spaces_worker_packet_valid(&p))return 6;
    p.ticket=1;if(!np_spaces_worker_packet_valid(&p))return 7;
    p.serial=1;p.ticket=0;p.operation=NP_SW_SUBMIT_MINIMIZED_SIBLING;p.request.operation=NP_HIDE_MINIMIZED;
    if(np_spaces_worker_packet_valid(&p))return 9;
    p.size=sizeof(NPSpacesSiblingWorkerRequest);if(!np_spaces_worker_packet_valid(&p))return 10;
    p.request.operation=NP_SHOW;if(np_spaces_worker_packet_valid(&p))return 11;
    p.operation=NP_SW_SUBMIT;if(np_spaces_worker_packet_valid(&p))return 12;
    NSString *path=@"/profile/Nearpane/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine";
    NSString *log=@"/profile/Nearpane/spaces-worker-test.jsonl";
    if(!profileOwnsWorker(path,log,@"test") || profileOwnsWorker(path,log,@"other") ||
       profileOwnsWorker(path,@"/other/Nearpane/spaces-worker-test.jsonl",@"test") ||
       profileOwnsWorker([path stringByAppendingString:@".copy"],log,@"test"))return 8;
    for(NSString *root in @[@"/Applications/Nearpane.app",@"/Applications/Nearpane Beta.app",
        @"/Users/test/Applications/Nearpane.app",@"/private/tmp/Nearpane.app"]) {
        if(![hostBundlePath([root stringByAppendingPathComponent:@"Contents/MacOS/NearpaneHost"]) isEqual:root])return 23;
    }
    for(NSString *host in @[@"Nearpane.app/Contents/MacOS/NearpaneHost",
        @"/Applications/Nearpane.app/Contents/Helpers/NearpaneHost",
        @"/Applications/Nearpane.app/Contents/MacOS/OtherHost",
        @"/Applications/Nearpane/Contents/MacOS/NearpaneHost",
        @"/Applications/../Nearpane.app/Contents/MacOS/NearpaneHost"]) {
        if(hostBundlePath(host))return 24;
    }
    NSDictionary *release=@{@"CFBundleIdentifier":@"com.holdsnow.nearpane.alpha",
        @"NearpaneReleasePreset":expectedVersion,@"CFBundleShortVersionString":expectedVersion,
        @"CFBundleVersion":expectedBuild,@"NearpaneStageEngineABI":@(NP_ENGINE_ABI)};
    if(!releaseParentMatches(release))return 13;
    for(NSString *key in release) {
        NSMutableDictionary *changed=[release mutableCopy];
        changed[key]=[key isEqual:@"NearpaneStageEngineABI"] ? @0 : @"other";
        if(releaseParentMatches(changed))return 14;
        [changed removeObjectForKey:key];if(releaseParentMatches(changed))return 15;
    }
    for(NSNumber *operation in @[@(NP_HIDE),@(NP_SHOW),@(NP_RESTORE),@(NP_TRIAL),
        @(NP_LAUNCH),@(NP_CLEAN_LAUNCH),@(NP_RELEASE_SPACES),@(NP_HIDE_MINIMIZED)]) {
        if(!needsOperationActivity(operation.unsignedIntValue))return 16;
    }
    for(NSNumber *operation in @[@(NP_PROBE),@(NP_READBACK),@(NP_HEALTH),@0,@(UINT32_MAX)]) {
        if(needsOperationActivity(operation.unsignedIntValue))return 17;
    }
    pending=[NSMutableSet set];activityPending=[NSMutableSet set];
    @try {
        beginOperationActivity();if(!operationActivity)return 18;
        id original=operationActivity;
        [pending addObjectsFromArray:@[@1,@2,@3]];
        [activityPending addObjectsFromArray:@[@1,@2]];
        // A second operation shares the activity. Neither a pending/cancelled
        // ticket nor another ticket's terminal result can end it prematurely.
        beginOperationActivity();endOperationActivityIfIdle();
        if(operationActivity!=original)return 19;
        completedTicket(@2);endOperationActivityIfIdle();
        if(operationActivity!=original || ![pending containsObject:@1])return 20;
        completedTicket(@1);endOperationActivityIfIdle();
        // An outstanding read-only result does not keep the activity alive.
        if(operationActivity || ![pending containsObject:@3])return 21;
        completedTicket(@3);
        // A rejected submit or an already-empty close has no retained ticket.
        beginOperationActivity();endOperationActivityIfIdle();
        if(operationActivity)return 22;
    } @finally {
        [pending removeAllObjects];[activityPending removeAllObjects];
        endOperationActivityIfIdle();pending=nil;activityPending=nil;
    }
    puts("Spaces worker protocol: PASS (sizes, correlation, installed profile, Spaces-only boundary and operation activity)");
    printf("Release host: %s (%s)\n",expectedVersion.UTF8String,expectedBuild.UTF8String);
    return 0;
}
int main(int argc,const char **argv) {
    if((argc==2 || argc==4) && !strcmp(argv[1],"--protocol-selftest")) {
        @autoreleasepool {
            return protocolSelfTest(argc==4 ? @(argv[2]) : @NP_R4_RELEASE_VERSION,
                                    argc==4 ? @(argv[3]) : @NP_R4_RELEASE_BUILD);
        }
    }
    if(argc!=3 || strcmp(argv[1],"--stdio"))return 2;
    signal(SIGPIPE,SIG_IGN);
    @autoreleasepool {
        NSUUID *nonce=[[NSUUID alloc] initWithUUIDString:@(argv[2])];
        if(!nonce)return 2;
        lifecycleNonce=nonce.UUIDString.lowercaseString;
        if(!privatePipesAndParent())return 3;
        // Legacy packets retain their existing authority. Any future owner-wide
        // operation also requires the durable exact-worker journal.
        (void)np_stage_owner_return_attach(STDERR_FILENO,lifecycleNonce.UTF8String,parentPID,parentBirth,workerBirth);
        for(int fd=STDIN_FILENO;fd<=STDOUT_FILENO;fd++) {
            int flags=fcntl(fd,F_GETFL);if(flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0)return 4;
        }
        [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
        dispatch_async(dispatch_get_main_queue(),^{
            // Start only after the native event loop services its first callback.
            // The callback itself does not wait for Rust, IPC or Accessibility.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
                int code=serve();dispatch_async(dispatch_get_main_queue(),^{exit(code);});
            });
        });
        [NSApp run];return 5;
    }
}
