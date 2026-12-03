#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "../../../Engine/nearpane-window-engine/src/spaces/platform.h"

// np_stage_desktops preserves the order of the same display's managed Spaces.
static int splitVisitKey(const NPStageDesktop *rows,int count,NPStageDesktop original,uint64_t native) {
    if(!rows||count<2||count>512||!native||!original.id||native==original.id)return -1;
    int from=-1,to=-1,currents=0;
    for(int i=0;i<count;i++){
        NPStageDesktop row=rows[i];
        if(!row.id||memcmp(row.display,original.display,16))return -1;
        for(int j=0;j<i;j++)if(rows[j].id==row.id)return -1;
        if(row.current)currents++;
        if(row.id==original.id&&row.current&&row.kind==0&&!memcmp(row.uuid,original.uuid,16))from=i;
        if(row.id==native&&row.kind==4&&!row.current)to=i;
    }
    if(currents!=1||from<0||to<0||abs(to-from)!=1)return -1;
    return to>from?124:123;
}

// A posted shortcut increments the system HID keyDown count. Authorize exactly
// that increment only after observing both original marked phases in order.
typedef struct {
    int64_t marker;
    pid_t sender;
    CGKeyCode key;
    unsigned phases;
    bool conflict;
} NPSplitShortcut;

static void splitShortcutPhase(NPSplitShortcut *s,CGEventType type,int64_t marker,int64_t sender,
                               int64_t key,CGEventFlags flags,bool repeat) {
    CGEventFlags modifiers=kCGEventFlagMaskControl|kCGEventFlagMaskCommand|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift;
    if(!s->marker||s->sender<=1||marker!=s->marker||sender!=s->sender||key!=s->key||repeat||
       (flags&modifiers)!=kCGEventFlagMaskControl||s->phases>=2||
       type!=(s->phases==0?kCGEventKeyDown:kCGEventKeyUp))s->conflict=true;
    else s->phases++;
}

static NSArray *splitShortcutCounters(NSArray *before,NPSplitShortcut s) {
    if(s.conflict||s.phases!=2||before.count!=5||[before[3] unsignedLongLongValue]>=UINT32_MAX)return nil;
    NSMutableArray *expected=[before mutableCopy];
    expected[3]=@([before[3] unsignedIntValue]+1);
    return expected;
}
