#ifndef NP_SPACES_BINDING_ATTRIBUTES_H
#define NP_SPACES_BINDING_ATTRIBUTES_H
#include <ApplicationServices/ApplicationServices.h>

/* AXWindows is one complete attribute value. Its count belongs to this returned
 * array, never to an earlier count query that can race a window's lifecycle.
 * The caller still inspects every listed entry and validates the receiver. */
typedef struct { CFArrayRef values; CFIndex count; AXError error; } NPStageBindingWindows;
static inline NPStageBindingWindows np_stage_binding_windows(CFTypeRef value, AXError result) {
    if(result!=kAXErrorSuccess)return (NPStageBindingWindows){NULL,0,result};
    if(!value || CFGetTypeID(value)!=CFArrayGetTypeID())
        return (NPStageBindingWindows){NULL,0,kAXErrorFailure};
    CFIndex count=CFArrayGetCount((CFArrayRef)value);
    if(count<0 || count>96)return (NPStageBindingWindows){NULL,count,kAXErrorFailure};
    return (NPStageBindingWindows){(CFArrayRef)value,count,kAXErrorSuccess};
}

typedef struct { pid_t pid; CGWindowID number; AXError pidError, numberError; } NPStageBindingIdentity;
typedef NPStageBindingIdentity (*NPStageBindingIdentityReader)(AXUIElementRef, void *);
typedef struct {
    AXUIElementRef target;
    AXError error;
    const char *phase;
    CFIndex index;
    CGWindowID number;
} NPStageBindingScan;

/* Discovery needs every listed identity. Once the exact receiver is retained,
 * an unrelated AX surface without a number cannot revoke that receiver's own
 * positive identity. Keep scanning: a later replacement still rejects it. This
 * does not authorize an absent target; the caller keeps its onscreen-list rule
 * and independently reads the retained PID, number, attributes and birth. */
static inline NPStageBindingScan np_stage_binding_scan(CFArrayRef windows, pid_t pid,
        CGWindowID number, AXUIElementRef original, NPStageBindingIdentityReader read, void *context) {
    NPStageBindingScan scan={NULL,kAXErrorSuccess,"target-not-listed",0,0};
    for(CFIndex index=0;index<CFArrayGetCount(windows);index++) {
        CFTypeRef value=CFArrayGetValueAtIndex(windows,index);
        scan.index=index;scan.number=0;
        if(!value || CFGetTypeID(value)!=AXUIElementGetTypeID()) {
            scan.error=kAXErrorFailure;scan.phase="listed-window-type";scan.target=NULL;return scan;
        }
        AXUIElementRef item=(AXUIElementRef)value;
        NPStageBindingIdentity identity=read(item,context);
        if(identity.pidError!=kAXErrorSuccess || identity.pid!=pid) {
            scan.error=identity.pidError==kAXErrorSuccess?kAXErrorFailure:identity.pidError;
            scan.phase="listed-window-pid";scan.target=NULL;return scan;
        }
        bool isOriginal=original && CFEqual(original,item);
        scan.number=identity.number;
        if(identity.numberError!=kAXErrorSuccess) {
            if(original && !isOriginal)continue;
            scan.error=identity.numberError;scan.phase="listed-window-number";scan.target=NULL;return scan;
        }
        if(isOriginal && identity.number!=number) {
            scan.error=kAXErrorFailure;scan.phase="original-number-changed";scan.target=NULL;return scan;
        }
        if(identity.number!=number)continue;
        if((original && !isOriginal) || (scan.target && !CFEqual(scan.target,item))) {
            scan.error=kAXErrorFailure;scan.phase="original-conflict";scan.target=NULL;return scan;
        }
        scan.target=item;
    }
    return scan;
}
static inline AXUIElementRef np_stage_binding_candidate(NPStageBindingScan scan,
        AXUIElementRef original, bool requireListed) {
    if(scan.error!=kAXErrorSuccess)return NULL;
    return scan.target ? scan.target : (original && !requireListed ? original : NULL);
}

/* Borrowed values from one options=0 AX multiple-attribute result. A successful
 * batch can contain a separate AXError or CFNull at any position; it is never
 * evidence that the attribute is false or has its usual value. No native reads
 * occur here, so mixed transport errors and positive denials are all inspected. */
typedef struct { CFTypeRef value; AXError error; } NPStageBindingValue;
static inline NPStageBindingValue np_stage_binding_value(CFArrayRef values, AXError result,
                                                         CFIndex index, CFTypeID expected) {
    if(result!=kAXErrorSuccess)return (NPStageBindingValue){NULL,result};
    if(!values || CFGetTypeID(values)!=CFArrayGetTypeID() || CFArrayGetCount(values)!=4 || index<0 || index>=4)
        return (NPStageBindingValue){NULL,kAXErrorFailure};
    CFTypeRef value=CFArrayGetValueAtIndex(values,index);
    if(!value || CFGetTypeID(value)==CFNullGetTypeID())return (NPStageBindingValue){NULL,kAXErrorNoValue};
    if(CFGetTypeID(value)==AXValueGetTypeID() && AXValueGetType((AXValueRef)value)==kAXValueAXErrorType) {
        AXError error=kAXErrorFailure;
        if(!AXValueGetValue((AXValueRef)value,kAXValueAXErrorType,&error) || error==kAXErrorSuccess)error=kAXErrorFailure;
        return (NPStageBindingValue){NULL,error};
    }
    return (NPStageBindingValue){value,CFGetTypeID(value)==expected?kAXErrorSuccess:kAXErrorFailure};
}

/* Missing evidence on the original receiver remains distinct from a positive
 * rejection. Neither result authorizes a write or claims a complete binding. */
static inline int32_t np_stage_binding_failure_status(bool sameBirth, bool rejected, bool unavailable) {
    if(!sameBirth || rejected)return 0;
    return unavailable ? kAXErrorCannotComplete : 0;
}
#endif
