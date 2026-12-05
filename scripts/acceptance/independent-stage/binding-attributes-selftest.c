/* Decode real CF/AX result objects through the production decoder. No window
 * queries or writes: options=0 may mix successful values and per-item errors. */
#include "../../../Engine/nearpane-window-engine/src/spaces/binding-attributes.h"
#include <stdbool.h>
#include <stdio.h>

static unsigned passed, failed;
static void check(const char *name, bool condition) {
    if (condition) passed++;
    else { failed++; fprintf(stderr, "FAIL: %s\n", name); }
}
static CFArrayRef four(CFTypeRef role, CFTypeRef subrole, CFTypeRef minimized, CFTypeRef fullscreen) {
    const void *values[] = { role, subrole, minimized, fullscreen };
    return CFArrayCreate(NULL, values, 4, &kCFTypeArrayCallBacks);
}
static bool decoded(CFArrayRef values, AXError batch, CFIndex index, CFTypeID type,
                    CFTypeRef expected, AXError error) {
    NPStageBindingValue observed = np_stage_binding_value(values, batch, index, type);
    return observed.value == expected && observed.error == error;
}

typedef struct { AXUIElementRef element; NPStageBindingIdentity identity; } ListedIdentity;
typedef struct { ListedIdentity values[3]; unsigned count, reads; } ListRead;
static NPStageBindingIdentity listedIdentity(AXUIElementRef element,void *opaque) {
    ListRead *read=opaque;read->reads++;
    for(unsigned i=0;i<read->count;i++)
        if(CFEqual(element,read->values[i].element))return read->values[i].identity;
    return (NPStageBindingIdentity){0,0,kAXErrorInvalidUIElement,kAXErrorInvalidUIElement};
}
static NPStageBindingScan scanList(const void **elements,CFIndex count,AXUIElementRef original,ListRead *read) {
    CFArrayRef windows=CFArrayCreate(NULL,elements,count,&kCFTypeArrayCallBacks);
    read->reads=0;
    NPStageBindingScan scan=np_stage_binding_scan(windows,77,55,original,listedIdentity,read);
    CFRelease(windows);return scan;
}
static void receiverScan(void) {
    // Real AX reference and CF-array decoding, with only the native identity
    // responses supplied here. No application is queried or window changed.
    AXUIElementRef original=AXUIElementCreateApplication(101);
    AXUIElementRef bystander=AXUIElementCreateApplication(102);
    AXUIElementRef replacement=AXUIElementCreateApplication(103);
    if(!original || !bystander || !replacement) {
        check("AX reference creation",false);goto done;
    }
    ListRead read={{{original,{77,55,kAXErrorSuccess,kAXErrorSuccess}},
                    {bystander,{77,0,kAXErrorSuccess,kAXErrorIllegalArgument}},
                    {replacement,{77,55,kAXErrorSuccess,kAXErrorSuccess}}},3,0};
    const void *values[]={bystander,original,replacement};
    const AXError unknown[]={kAXErrorIllegalArgument,kAXErrorCannotComplete,kAXErrorNoValue,kAXErrorInvalidUIElement};
    for(unsigned i=0;i<sizeof(unknown)/sizeof(unknown[0]);i++) {
        read.values[1].identity.numberError=unknown[i];
        NPStageBindingScan scan=scanList(values,2,original,&read);
        check("an unidentified bystander cannot revoke the listed original",
              scan.error==kAXErrorSuccess && scan.target==original && read.reads==2 &&
              np_stage_binding_candidate(scan,original,true)==original);
        scan=scanList(values,2,NULL,&read);
        check("initial discovery still needs every listed identity",
              scan.error==unknown[i] && !np_stage_binding_candidate(scan,NULL,true));
        scan=scanList(values,3,original,&read);
        check("a replacement after an unidentified bystander still rejects the original",
              scan.error==kAXErrorFailure && read.reads==3 && !np_stage_binding_candidate(scan,original,false));
        read.values[0].identity.numberError=unknown[i];
        scan=scanList(values,2,original,&read);
        check("an unreadable original never inherits the bystander allowance",
              scan.error==unknown[i] && !np_stage_binding_candidate(scan,original,false));
        read.values[0].identity.numberError=kAXErrorSuccess;
    }
    NPStageBindingScan absent=scanList(values,1,original,&read);
    check("an onscreen original must still be listed",
          absent.error==kAXErrorSuccess && !np_stage_binding_candidate(absent,original,true));
    check("an offscreen candidate remains the retained object for independent validation",
          np_stage_binding_candidate(absent,original,false)==original);
    read.values[0].identity.number=56;
    NPStageBindingScan changed=scanList(values,2,original,&read);
    check("a changed original number is a positive rejection",
          changed.error==kAXErrorFailure && !np_stage_binding_candidate(changed,original,false));
    read.values[0].identity.number=55;
    read.values[1].identity.pid=88;
    changed=scanList(values,2,original,&read);
    check("a contradictory listed PID remains a rejection",changed.error==kAXErrorFailure);
    read.values[1].identity.pid=77;
    const void *malformed[]={kCFBooleanTrue,original};
    changed=scanList(malformed,2,original,&read);
    check("an invalid list entry remains a rejection",changed.error==kAXErrorFailure);
    const void *targetFirst[]={original,bystander,replacement};
    changed=scanList(targetFirst,3,original,&read);
    check("finding the original does not stop the scan before a replacement",
          changed.error==kAXErrorFailure && read.reads==3);
    read.values[1].identity.number=66;read.values[1].identity.numberError=kAXErrorSuccess;
    changed=scanList(values,2,NULL,&read);
    check("complete initial discovery still finds the actual target",
          changed.error==kAXErrorSuccess && changed.target==original);
    read.values[0].identity.pidError=kAXErrorCannotComplete;
    changed=scanList(values,2,original,&read);
    check("the original owner read must remain positive",changed.error==kAXErrorCannotComplete);
 done:
    if(original)CFRelease(original);if(bystander)CFRelease(bystander);if(replacement)CFRelease(replacement);
}

int main(void) {
    // Decode the actual complete array passed to the production identity scan.
    // A later complete value can grow or shrink; no old count truncates it or
    // turns that unrelated lifecycle change into an original-receiver failure.
    const void *entries[97];
    for(unsigned i=0;i<97;i++)entries[i]=i%2?kCFBooleanTrue:kCFBooleanFalse;
    const CFIndex counts[]={3,2,4,0,96};
    for(unsigned i=0;i<sizeof(counts)/sizeof(counts[0]);i++) {
        CFArrayRef windows=CFArrayCreate(NULL,entries,counts[i],&kCFTypeArrayCallBacks);
        NPStageBindingWindows listed=np_stage_binding_windows(windows,kAXErrorSuccess);
        check("the complete current window array supplies its own count",
              listed.error==kAXErrorSuccess && listed.values==windows && listed.count==counts[i]);
        if(counts[i])check("the last returned entry remains in the identity scan",
                          listed.values && CFArrayGetValueAtIndex(listed.values,counts[i]-1)==entries[counts[i]-1]);
        CFRelease(windows);
    }
    CFArrayRef tooMany=CFArrayCreate(NULL,entries,97,&kCFTypeArrayCallBacks);
    NPStageBindingWindows listed=np_stage_binding_windows(tooMany,kAXErrorSuccess);
    check("the existing whole-list size bound is preserved",
          listed.error==kAXErrorFailure && !listed.values && listed.count==97);
    listed=np_stage_binding_windows(tooMany,kAXErrorCannotComplete);
    check("an unavailable list is not decoded as a successful snapshot",
          listed.error==kAXErrorCannotComplete && !listed.values);
    CFRelease(tooMany);
    listed=np_stage_binding_windows(NULL,kAXErrorSuccess);
    check("a missing list is not an empty successful list",listed.error==kAXErrorFailure && !listed.values);
    listed=np_stage_binding_windows(kCFBooleanFalse,kAXErrorSuccess);
    check("a wrong list container cannot reach the identity scan",listed.error==kAXErrorFailure && !listed.values);
    listed=np_stage_binding_windows(NULL,kAXErrorAttributeUnsupported);
    check("an unsupported window list preserves its actual error",
          listed.error==kAXErrorAttributeUnsupported && !listed.values);

    receiverScan();
    check("a positive rejection wins over missing original transport",
          np_stage_binding_failure_status(true,true,true)==0);
    check("a replaced process cannot qualify missing original transport",
          np_stage_binding_failure_status(false,false,true)==0);
    check("the original transport result keeps its own error",
          np_stage_binding_failure_status(true,false,true)==kAXErrorCannotComplete);
    CFTypeID string = CFStringGetTypeID(), boolean = CFBooleanGetTypeID();
    CFArrayRef values = four(kAXWindowRole, kAXStandardWindowSubrole, kCFBooleanFalse, kCFBooleanFalse);
    check("role is borrowed without changing identity", decoded(values, kAXErrorSuccess, 0, string, kAXWindowRole, kAXErrorSuccess));
    check("standard subrole", decoded(values, kAXErrorSuccess, 1, string, kAXStandardWindowSubrole, kAXErrorSuccess));
    check("minimized false", decoded(values, kAXErrorSuccess, 2, boolean, kCFBooleanFalse, kAXErrorSuccess));
    check("fullscreen false", decoded(values, kAXErrorSuccess, 3, boolean, kCFBooleanFalse, kAXErrorSuccess));
    check("batch transport error is preserved", decoded(values, kAXErrorCannotComplete, 0, string, NULL, kAXErrorCannotComplete));
    check("batch unsupported error is preserved", decoded(values, kAXErrorAttributeUnsupported, 3, boolean, NULL, kAXErrorAttributeUnsupported));
    check("negative index", decoded(values, kAXErrorSuccess, -1, string, NULL, kAXErrorFailure));
    check("past-end index", decoded(values, kAXErrorSuccess, 4, boolean, NULL, kAXErrorFailure));
    CFRelease(values);

    AXError unavailable = kAXErrorCannotComplete, unsupported = kAXErrorAttributeUnsupported, success = kAXErrorSuccess;
    AXValueRef unavailableValue = AXValueCreate(kAXValueAXErrorType, &unavailable);
    AXValueRef unsupportedValue = AXValueCreate(kAXValueAXErrorType, &unsupported);
    AXValueRef successValue = AXValueCreate(kAXValueAXErrorType, &success);
    if (!unavailableValue || !unsupportedValue || !successValue) {
        check("AX error fixture creation", false);
        if (unavailableValue) CFRelease(unavailableValue);
        if (unsupportedValue) CFRelease(unsupportedValue);
        if (successValue) CFRelease(successValue);
        return 2;
    }
    values = four(unavailableValue, kAXStandardWindowSubrole, kCFBooleanFalse, kCFBooleanTrue);
    check("per-role timeout remains unavailable", decoded(values, kAXErrorSuccess, 0, string, NULL, kAXErrorCannotComplete));
    check("another field survives role timeout", decoded(values, kAXErrorSuccess, 1, string, kAXStandardWindowSubrole, kAXErrorSuccess));
    check("fullscreen true is visible after earlier timeout", decoded(values, kAXErrorSuccess, 3, boolean, kCFBooleanTrue, kAXErrorSuccess));
    CFRelease(values);

    values = four(kAXButtonRole, unsupportedValue, unavailableValue, kCFBooleanFalse);
    check("wrong role string remains available for rejection", decoded(values, kAXErrorSuccess, 0, string, kAXButtonRole, kAXErrorSuccess));
    check("per-subrole unsupported remains a rejection", decoded(values, kAXErrorSuccess, 1, string, NULL, kAXErrorAttributeUnsupported));
    check("per-minimized timeout is separate from other rejections", decoded(values, kAXErrorSuccess, 2, boolean, NULL, kAXErrorCannotComplete));
    check("later field remains inspectable", decoded(values, kAXErrorSuccess, 3, boolean, kCFBooleanFalse, kAXErrorSuccess));
    CFRelease(values);

    values = four(kCFNull, kAXStandardWindowSubrole, kCFNull, successValue);
    check("null role has no value", decoded(values, kAXErrorSuccess, 0, string, NULL, kAXErrorNoValue));
    check("null minimized does not become false", decoded(values, kAXErrorSuccess, 2, boolean, NULL, kAXErrorNoValue));
    check("wrapped success is not an attribute value", decoded(values, kAXErrorSuccess, 3, boolean, NULL, kAXErrorFailure));
    CFRelease(values);

    int zero = 0;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &zero);
    CGPoint point = CGPointZero;
    AXValueRef pointValue = AXValueCreate(kAXValueCGPointType, &point);
    if (!number || !pointValue) {
        check("typed fixture creation", false);
    } else {
        values = four(kCFBooleanFalse, pointValue, number, CFSTR("false"));
        check("boolean is not a role string", decoded(values, kAXErrorSuccess, 0, string, kCFBooleanFalse, kAXErrorFailure));
        check("non-error AXValue is not a subrole", decoded(values, kAXErrorSuccess, 1, string, pointValue, kAXErrorFailure));
        check("zero number is not minimized false", decoded(values, kAXErrorSuccess, 2, boolean, number, kAXErrorFailure));
        check("false string is not fullscreen false", decoded(values, kAXErrorSuccess, 3, boolean, CFSTR("false"), kAXErrorFailure));
        CFRelease(values);
    }
    if (number) CFRelease(number);
    if (pointValue) CFRelease(pointValue);

    const void *shortValues[] = { kAXWindowRole, kAXStandardWindowSubrole, kCFBooleanFalse };
    values = CFArrayCreate(NULL, shortValues, 3, &kCFTypeArrayCallBacks);
    check("partial array is rejected even for its first field", decoded(values, kAXErrorSuccess, 0, string, NULL, kAXErrorFailure));
    CFRelease(values);
    check("missing array", decoded(NULL, kAXErrorSuccess, 0, string, NULL, kAXErrorFailure));
    check("wrong container type", decoded((CFArrayRef)kCFBooleanFalse, kAXErrorSuccess, 0, string, NULL, kAXErrorFailure));
    CFRelease(unavailableValue);
    CFRelease(unsupportedValue);
    CFRelease(successValue);
    printf("{\"schema\":1,\"status\":\"%s\",\"passed\":%u,\"failed\":%u,\"windowWrites\":0}\n",
           failed ? "FAIL" : "PASS", passed, failed);
    return failed ? 1 : 0;
}
