// An optional pre-click observation for the settled mixed measurement. It cannot establish presentation.
static BOOL r4FeedbackClock(NSDictionary *row) {
    for (NSString *field in @[@"low",@"high",@"callback"]) {
        id value=row[field];
        if (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue])) return NO;
    }
    double low=[row[@"low"] doubleValue], high=[row[@"high"] doubleValue], callback=[row[@"callback"] doubleValue];
    return low<=high && high-low<=.001 && low<=callback && callback-low<.15;
}

static BOOL r4CleanCardEdges(NSDictionary *row,CGRect card) {
    double top=CGRectGetMinY(card),bottom=CGRectGetMaxY(card);
    for (NSString *field in @[@"top",@"lightTop",@"bottom",@"lightBottom"]) {
        NSArray *edges=row[field];
        if (![edges isKindOfClass:NSArray.class]) return NO;
        BOOL isTop=[field isEqual:@"top"] || [field isEqual:@"lightTop"];
        for (id y in edges) {
            if (![y isKindOfClass:NSNumber.class]) return NO;
            if (isTop ? [y doubleValue]==top || [y doubleValue]==top+1
                      : [y doubleValue]==bottom-1 || [y doubleValue]==bottom-2) return NO;
        }
    }
    return YES;
}

static NSDictionary *r4CleanBaseline(NSArray *rows,NSDictionary *host,NSString *nonce,CGRect panel,CGRect card,double now) {
    NSDictionary *display=nil;
    for (NSDictionary *row in rows.reverseObjectEnumerator) {
        if ([row[@"status"] isEqual:@"FRAME"]) {display=row;break;}
        if (! [row[@"status"] isEqual:@"FRAME_WITHOUT_TARGET_PANEL"]) return nil;
    }
    if (!display || ![display[@"nonce"] isEqual:nonce] || ![display[@"panel"] isEqual:r4Frame(panel)] ||
        !r4FeedbackClock(display) || [display[@"high"] doubleValue]>now || now-[display[@"low"] doubleValue]>.75 ||
        !r4CleanCardEdges(display,card)) return nil;
    for (NSString *k in @[@"pid",@"birth",@"number"])
        if (![display[k] isEqual:host[k]]) return nil;
    NSArray *strip=display[@"strip"];
    if (![strip isKindOfClass:NSArray.class] || strip.count!=4 ||
        ![display[@"captureID"] isKindOfClass:NSString.class] || ![display[@"scopeRevision"] isKindOfClass:NSNumber.class] ||
        ![display[@"ticks"] isKindOfClass:NSNumber.class] || ![display[@"hid"] isKindOfClass:NSArray.class] ||
        [display[@"hid"] count]!=5 || ![display[@"requiresPanelExclusion"] isKindOfClass:NSNumber.class]) return nil;
    for (id item in strip) if (![item isKindOfClass:NSNumber.class]) return nil;
    double x=[strip[0] doubleValue],y=[strip[1] doubleValue];
    if ([strip[2] doubleValue]!=60 || !CGRectContainsRect(panel,card) || card.size.width!=panel.size.width ||
        x<CGRectGetMinX(card)+12 || x+60>CGRectGetMaxX(card)-12 || y>CGRectGetMinY(card) ||
        y+[strip[3] doubleValue]<CGRectGetMaxY(card)) return nil;
    if ([display[@"requiresPanelExclusion"] boolValue]) {
        NSDictionary *other=nil;
        for (NSDictionary *row in rows) {
            if (![row[@"status"] isEqual:@"FRAME_WITHOUT_TARGET_PANEL"] ||
                ![row[@"ticks"] isEqual:display[@"ticks"]] || ![row[@"captureID"] isEqual:display[@"captureID"]]) continue;
            if (other) return nil;
            other=row;
        }
        if (!other || !r4FeedbackClock(other) || !r4CleanCardEdges(other,card) ||
            MAX([display[@"low"] doubleValue],[other[@"low"] doubleValue])>MIN([display[@"high"] doubleValue],[other[@"high"] doubleValue])) return nil;
        for (NSString *k in @[@"pid",@"birth",@"number",@"nonce",@"panel",@"strip",@"hid",@"requiresPanelExclusion"])
            if (![other[k] isEqual:display[k]]) return nil;
    }
    return [display dictionaryWithValuesForKeys:@[@"captureID",@"ticks",@"scopeRevision",@"low",@"high",@"requiresPanelExclusion"]];
}

static NSArray *r4RecentRawFrames(NSString *path) {
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
    if (fd<0) return nil;
    struct stat st={0};
    if (fstat(fd,&st)!=0 || !S_ISREG(st.st_mode) || st.st_uid!=getuid() || st.st_nlink!=1 || st.st_size<=0) {close(fd);return nil;}
    off_t length=MIN(st.st_size,32768),offset=st.st_size-length;
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)length];
    ssize_t n=pread(fd,data.mutableBytes,(size_t)length,offset);
    close(fd);
    if (n!=length) return nil;
    NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSArray *lines=[text componentsSeparatedByString:@"\n"];
    NSMutableArray *rows=[NSMutableArray array];
    for (NSUInteger i=offset?1:0;i+1<lines.count;i++) {
        NSData *line=[lines[i] dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *row=[NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        [rows addObject:row];
    }
    return rows;
}
