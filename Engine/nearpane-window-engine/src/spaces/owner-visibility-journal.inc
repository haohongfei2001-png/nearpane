// Private to the original worker process. The durable marker is separate from
// its bounded diagnostic tail and every existing window lease.
#import <fcntl.h>
#import <sys/stat.h>
#import <errno.h>
#import <stdatomic.h>
#import "../../include/nearpane_window_engine.h"

@interface NPOwnerVisibilityJournal : NSObject {
@public
    int directory, marker;
    NSString *markerName, *nonce;
    pid_t parentPID;
    uint64_t parentBirth, workerBirth;
    NSData *record;
    BOOL removalNeedsSync;
}
@end
@implementation NPOwnerVisibilityJournal
- (instancetype)init {
    self=[super init];
    if(self){ directory=-1;marker=-1; }
    return self;
}
- (void)dealloc { if(marker>=0)close(marker);if(directory>=0)close(directory); }
@end
static NPOwnerVisibilityJournal *visibilityJournal;
static atomic_bool visibilityGuard;

static BOOL sameVisibilityInode(const struct stat *a,const struct stat *b) {
    return S_ISREG(a->st_mode)&&S_ISREG(b->st_mode)&&a->st_uid==getuid()&&b->st_uid==getuid()&&
        a->st_nlink==1&&b->st_nlink==1&&!(a->st_mode&077)&&!(b->st_mode&077)&&
        a->st_dev==b->st_dev&&a->st_ino==b->st_ino;
}
static NPOwnerVisibilityJournal *openVisibilityJournal(int diagnostic,NSString *nonce,pid_t parent,uint64_t parentBirth,uint64_t workerBirth) {
    NSUUID *uuid=[[NSUUID alloc] initWithUUIDString:nonce];
    if(!uuid||![uuid.UUIDString.lowercaseString isEqual:nonce]||parent<=1||!parentBirth||!workerBirth)return nil;
    char path[PATH_MAX]={0};struct stat opened={0},named={0},dir={0};
    if(fcntl(diagnostic,F_GETPATH,path)<0||fstat(diagnostic,&opened)<0)return nil;
    NSString *file=[NSString stringWithUTF8String:path],*name=[NSString stringWithFormat:@"spaces-worker-%@.jsonl",nonce];
    if(![file.lastPathComponent isEqual:name])return nil;
    NPOwnerVisibilityJournal *j=[NPOwnerVisibilityJournal new];
    j->directory=open(file.stringByDeletingLastPathComponent.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(j->directory<0||fstat(j->directory,&dir)||!S_ISDIR(dir.st_mode)||dir.st_uid!=getuid()||(dir.st_mode&022)||
       fstatat(j->directory,name.fileSystemRepresentation,&named,AT_SYMLINK_NOFOLLOW)||!sameVisibilityInode(&opened,&named))return nil;
    j->nonce=nonce;j->markerName=[NSString stringWithFormat:@"spaces-owner-visibility-%@.jsonl",nonce];
    j->parentPID=parent;j->parentBirth=parentBirth;j->workerBirth=workerBirth;
    return j;
}
static int visibilityMarkerState(NPOwnerVisibilityJournal *j);
int32_t np_stage_owner_return_attach(int diagnostic,const char *nonce,int32_t parent,uint64_t parentBirth,uint64_t workerBirth) {
    @autoreleasepool {
        if(visibilityJournal||!nonce||parent!=getppid()||birth(parent)!=parentBirth||birth(getpid())!=workerBirth)return 0;
        visibilityJournal=openVisibilityJournal(diagnostic,[NSString stringWithUTF8String:nonce],parent,parentBirth,workerBirth);
        atomic_store(&visibilityGuard,visibilityMarkerState(visibilityJournal)!=0);
        return visibilityJournal!=nil;
    }
}
static int visibilityMarkerState(NPOwnerVisibilityJournal *j) {
    if(!j)return 0; // A legacy in-process engine has no worker journal and cannot prepare this operation.
    if(j->marker>=0||j->removalNeedsSync)return 1;
    struct stat row={0};
    if(fstatat(j->directory,j->markerName.fileSystemRepresentation,&row,AT_SYMLINK_NOFOLLOW)==0)return 1;
    return errno==ENOENT?0:-1;
}
int32_t np_stage_owner_return_guarded(void) { return atomic_load(&visibilityGuard); }
int32_t np_stage_owner_return_pending(void) { @synchronized(visibilityJournal){ return visibilityMarkerState(visibilityJournal); } }
static BOOL writeVisibilityRecord(NPOwnerVisibilityJournal *j,NSDictionary *identity) {
    if(!j||!identity||visibilityMarkerState(j)!=0)return NO;
    NSDictionary *row=@{@"schema":@1,@"phase":@"prepared",@"lifecycleNonce":j->nonce,
        @"workerPID":@(getpid()),@"workerBirth":@(j->workerBirth),@"hostPID":@(j->parentPID),@"hostBirth":@(j->parentBirth),
        @"sourceWasHidden":@NO,@"original":identity};
    NSMutableData *bytes=[[NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:NULL] mutableCopy];
    if(!bytes.length||bytes.length>8192)return NO;
    [bytes appendBytes:"\n" length:1];
    int fd=openat(j->directory,j->markerName.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
    if(fd<0)return NO;
    atomic_store(&visibilityGuard,true);
    j->marker=fd;j->record=bytes;
    const uint8_t *p=bytes.bytes;size_t offset=0;
    while(offset<bytes.length){
        ssize_t n=write(fd,p+offset,bytes.length-offset);
        if(n<0&&errno==EINTR)continue;
        if(n<=0)return NO;
        offset+=(size_t)n;
    }
    return fsync(fd)==0&&fcntl(fd,F_FULLFSYNC)==0&&fsync(j->directory)==0;
}
static BOOL originalVisibilityRecord(NPOwnerVisibilityJournal *j,NSData *expected,BOOL permitPartial) {
    if(!j||!expected||j->marker<0||![j->record isEqual:expected]||j->removalNeedsSync)return NO;
    struct stat opened={0},named={0};
    if(fstat(j->marker,&opened)||fstatat(j->directory,j->markerName.fileSystemRepresentation,&named,AT_SYMLINK_NOFOLLOW)||
       !sameVisibilityInode(&opened,&named)||opened.st_size<0||(uint64_t)opened.st_size>expected.length||
       (!permitPartial&&opened.st_size!=(off_t)expected.length))return NO;
    // A failed prepare may have persisted only a prefix. Even that prefix
    // must still belong to this file and to this exact original intent.
    NSMutableData *actual=[NSMutableData dataWithLength:(NSUInteger)opened.st_size];
    return actual.length==0||(pread(j->marker,actual.mutableBytes,actual.length,0)==(ssize_t)actual.length&&
        memcmp(actual.bytes,expected.bytes,actual.length)==0);
}
static BOOL sealVisibilityRecord(NPOwnerVisibilityJournal *j,NSData *expected,uint64_t ticket,NSString *intent) {
    if(!ticket||!intent||!originalVisibilityRecord(j,expected,NO))return NO;
    NSDictionary *event=@{@"phase":@"dispatchMayHaveOccurred",@"ticket":@(ticket),@"intent":intent};
    NSData *entry=[NSJSONSerialization dataWithJSONObject:event options:NSJSONWritingSortedKeys error:NULL];
    if(!entry.length)return NO;
    NSMutableData *next=[expected mutableCopy];
    [next appendData:entry];[next appendBytes:"\n" length:1];
    j->record=next;
    const uint8_t *bytes=next.bytes;size_t offset=expected.length;
    while(offset<next.length){
        ssize_t n=pwrite(j->marker,bytes+offset,next.length-offset,(off_t)offset);
        if(n<0&&errno==EINTR)continue;
        if(n<=0)return NO;
        offset+=(size_t)n;
    }
    return fsync(j->marker)==0&&fcntl(j->marker,F_FULLFSYNC)==0&&originalVisibilityRecord(j,next,NO);
}
static BOOL removeVisibilityRecord(NPOwnerVisibilityJournal *j,NSData *expected,BOOL permitPartial) {
    if(!j||!expected||j->marker<0||![j->record isEqual:expected])return NO;
    if(!j->removalNeedsSync){
        if(!originalVisibilityRecord(j,expected,permitPartial))return NO;
        if(unlinkat(j->directory,j->markerName.fileSystemRepresentation,0)!=0)return NO;
        j->removalNeedsSync=YES;
    }
    if(fsync(j->directory)!=0)return NO;
    struct stat replacement={0};
    if(fstatat(j->directory,j->markerName.fileSystemRepresentation,&replacement,AT_SYMLINK_NOFOLLOW)==0||errno!=ENOENT)return NO;
    close(j->marker);j->marker=-1;j->record=nil;j->removalNeedsSync=NO;
    atomic_store(&visibilityGuard,false);
    return YES;
}
