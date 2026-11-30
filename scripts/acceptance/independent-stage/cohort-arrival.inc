// The third document is created after the original three-window grant. Answer
// only its live signed Host, from the fixture's own retained AppKit objects.
#import <sys/socket.h>
#import <sys/un.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <errno.h>

static NSString *arrivalPath;
static dispatch_source_t arrivalSource;
static dev_t arrivalDevice;
static ino_t arrivalInode;
static NSMutableSet<NSString *> *arrivalChallenges;

static BOOL arrivalPeer(int fd) {
    pid_t pid=0; socklen_t bytes=sizeof(pid); uid_t uid=0; gid_t gid=0;
    char path[PROC_PIDPATHINFO_MAXSIZE]={0};
    return getpeereid(fd,&uid,&gid)==0 && uid==getuid() &&
        getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&pid,&bytes)==0 && bytes==sizeof(pid) && pid>1 &&
        proc_pidpath(pid,path,sizeof(path))>0 &&
        !strcmp(path,"/Applications/Nearpane.app/Contents/MacOS/NearpaneHost");
}
static void readArrival(int fd) {
    struct timeval timeout={1,0};
    setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    int one=1; setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
    if(!arrivalPeer(fd))return;
    char buf[1024]; size_t used=0;
    while(used<sizeof(buf)) {
        ssize_t n=recv(fd,buf+used,sizeof(buf)-used,0);
        if(n<=0)return;
        used+=(size_t)n;
        if(memchr(buf,'\n',used))break;
    }
    if(!used||buf[used-1]!='\n'||memchr(buf,'\n',used-1))return;
    id raw=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:buf length:used] options:0 error:NULL];
    if(![raw isKindOfClass:NSDictionary.class]||[raw count]!=3||![raw[@"nonce"] isKindOfClass:NSString.class]||[raw[@"nonce"] caseInsensitiveCompare:nonce]!=NSOrderedSame||
       ![raw[@"challenge"] isKindOfClass:NSString.class]||![[NSUUID alloc]initWithUUIDString:raw[@"challenge"]]||
       ![raw[@"sequence"] isKindOfClass:NSNumber.class]||[raw[@"sequence"] integerValue]<=0)return;
    __block NSData *reply=nil;
    dispatch_sync(dispatch_get_main_queue(),^{
        NSString *challenge=[raw[@"challenge"] lowercaseString];
        if(!arrivalPeer(fd)||arrivalChallenges.count>=32||[arrivalChallenges containsObject:challenge]||
           documents.count!=3||lastCreatedIndex!=2||![raw[@"sequence"] isEqual:@(lastCreatedSequence)]||
           lastCreatedSequence!=commandSequence)return;
        NSWindow *a0=documents[0],*a1=documents[1],*a2=documents[2];
        if(![NSApp.windows containsObject:a0]||![NSApp.windows containsObject:a1]||![NSApp.windows containsObject:a2]||!a2.isVisible||a2.isMiniaturized||
           a0.windowNumber<=0||a1.windowNumber<=0||a2.windowNumber<=0||
           a0.windowNumber==a1.windowNumber||a2.windowNumber==a0.windowNumber||a2.windowNumber==a1.windowNumber)return;
        reply=[NSJSONSerialization dataWithJSONObject:@{@"nonce":nonce,@"challenge":raw[@"challenge"],
            @"sequence":@(lastCreatedSequence),@"pid":@(getpid()),@"birth":@(birth()),@"index":@2,
            @"number":@(a2.windowNumber),@"originalNumbers":@[@(a0.windowNumber),@(a1.windowNumber)]} options:0 error:NULL];
        [arrivalChallenges addObject:challenge];
    });
    if(reply) {
        NSMutableData *line=[reply mutableCopy]; [line appendBytes:"\n" length:1];
        const char *data=line.bytes;
        for(size_t pos=0;pos<line.length;) {
            ssize_t n=send(fd,data+pos,line.length-pos,0);if(n<=0)break;pos+=(size_t)n;
        }
    }
}
static BOOL openArrival(void) {
    NSString *expected=[NSString stringWithFormat:@"/private/tmp/nearpane-r4-product.%@/A",nonce.lowercaseString];
    if(![expected isEqual:directory]||![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"])return NO;
    struct stat folder;
    if(lstat(directory.fileSystemRepresentation,&folder)||!S_ISDIR(folder.st_mode)||folder.st_uid!=getuid()||(folder.st_mode&077))return NO;
    arrivalPath=[directory stringByAppendingPathComponent:@"arrival.sock"];
    struct sockaddr_un address={.sun_family=AF_UNIX};
    if(strlcpy(address.sun_path,arrivalPath.fileSystemRepresentation,sizeof(address.sun_path))>=sizeof(address.sun_path))return NO;
    int server=socket(AF_UNIX,SOCK_STREAM,0);if(server<0)return NO;
    address.sun_len=SUN_LEN(&address);
    if(bind(server,(struct sockaddr *)&address,address.sun_len)||listen(server,4)||fcntl(server,F_SETFL,O_NONBLOCK)||
       chmod(address.sun_path,0600)) {close(server);return NO;}
    struct stat node;if(lstat(address.sun_path,&node)||!S_ISSOCK(node.st_mode)){close(server);return NO;}
    arrivalDevice=node.st_dev;arrivalInode=node.st_ino;arrivalChallenges=[NSMutableSet new];
    dispatch_queue_t queue=dispatch_queue_create("nearpane.signed-fixture.arrival",DISPATCH_QUEUE_SERIAL);
    arrivalSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,server,0,queue);
    if(!arrivalSource){close(server);return NO;}
    dispatch_source_set_event_handler(arrivalSource,^{
        int fd=accept(server,NULL,NULL); if(fd>=0){readArrival(fd);close(fd);}
    });
    dispatch_source_set_cancel_handler(arrivalSource,^{close(server);});
    dispatch_resume(arrivalSource);return YES;
}
static void closeArrival(void) {
    if(arrivalSource) {
        dispatch_source_cancel(arrivalSource);struct stat node;
        if(!lstat(arrivalPath.fileSystemRepresentation,&node)&&S_ISSOCK(node.st_mode)&&node.st_dev==arrivalDevice&&node.st_ino==arrivalInode)
            unlink(arrivalPath.fileSystemRepresentation);
    }
}
