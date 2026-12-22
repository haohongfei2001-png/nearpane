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
