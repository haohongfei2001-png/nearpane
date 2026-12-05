#ifndef NP_SPACES_BINDING_ATTRIBUTES_H
#define NP_SPACES_BINDING_ATTRIBUTES_H
#include <ApplicationServices/ApplicationServices.h>

/* AXWindows is one complete attribute value. Its count belongs to this returned
 * array, never to an earlier count query that can race a window's lifecycle.
 * The caller still checks every listed identity and the retained receiver. */
typedef struct { CFArrayRef values; CFIndex count; AXError error; } NPStageBindingWindows;
static inline NPStageBindingWindows np_stage_binding_windows(CFTypeRef value, AXError result) {
    if(result!=kAXErrorSuccess)return (NPStageBindingWindows){NULL,0,result};
    if(!value || CFGetTypeID(value)!=CFArrayGetTypeID())
        return (NPStageBindingWindows){NULL,0,kAXErrorFailure};
    CFIndex count=CFArrayGetCount((CFArrayRef)value);
    if(count<0 || count>96)return (NPStageBindingWindows){NULL,count,kAXErrorFailure};
    return (NPStageBindingWindows){(CFArrayRef)value,count,kAXErrorSuccess};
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

/* A partial list can only qualify a fresh observation. Any independent
 * rejection, another failed field or changed generation keeps it invalid. */
static inline int32_t np_stage_binding_failure_status(bool sameBirth, bool rejected,
                                                       bool unavailable, bool missingListedNumber) {
    if(!sameBirth || rejected)return 0;
    if(missingListedNumber)return unavailable ? 0 : kAXErrorIllegalArgument;
    return unavailable ? kAXErrorCannotComplete : 0;
}
#endif
