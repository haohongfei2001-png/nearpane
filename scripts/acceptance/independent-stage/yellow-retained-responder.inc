// This arm starts only after the independent keyboard experiment has closed.
// No observation or input here completes a product retirement.
static NSDictionary *yellowClearRetainedResponder(NSDictionary *target, AXUIElementRef original,
                                                 YellowNumberReader reader, id field, NSDictionary *prior) {
    NSMutableDictionary *r=[@{@"observed":@NO,@"outcome":@"hiddenOriginalInputUnconfirmed",
        @"setAttempts":@0,@"usedForRetirement":@NO} mutableCopy];
    r[@"source"]=prior[@"source"]?:NSNull.null;
    NSDictionary *key=prior[@"independentRouting"];
    if(![prior[@"outcome"] isEqual:@"hiddenOriginalReceivedKeyAfterOrdinaryHide"]||
       ![key[@"verified"] isEqual:@YES]||![key[@"receiverWindows"] isEqual:@[target[@"number"]]]||
       ![key[@"appDeliveries"] isEqual:@1]||![key[@"appUnassignedDeliveries"] isEqual:@0]||
       [key[@"timestamp"] doubleValue]<[prior[@"deadline"] doubleValue]||!field)return r;
    double sealedAt=yellowNow();
    NSDictionary *sealed=@{@"nonce":runNonce,@"sealed":@(sealedAt),@"originalExperiment":prior};
    NSString *path=[outDirectory stringByAppendingPathComponent:@"responder-sealed-input.json"];
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:sealed options:NSJSONWritingSortedKeys error:NULL];
    r[@"outcome"]=@"originalResponderInputNotSealed";
    if(!bytes||![bytes writeToFile:path options:NSDataWritingWithoutOverwriting error:NULL]||![sealed isEqual:readJSON(path)])return r;
    r[@"priorSealed"]=@(sealedAt);
    double deadline=yellowNow()+3;r[@"deadline"]=@(deadline);
    r[@"outcome"]=@"originalResponderBindingUnconfirmed";
    NSDictionary *attributes=documentFocusedAttributes(target,original,reader,&field,NO);
    r[@"before"]=attributes;
    NSDictionary *originalField=attributes[@"originalResponder"];
    if(![attributes[@"currentIsRetainedResponder"] isEqual:@YES]||![attributes[@"containerIsOriginal"] isEqual:@YES]||
       ![attributes[@"containingNumber"] isEqual:target[@"number"]]||![originalField[@"role"] isEqual:@"AXTextField"]||
       ![originalField[@"settable"] isEqual:@YES]||![originalField[@"supportsFocused"] isEqual:@YES]||
       ![originalField[@"boolean"] isEqual:@YES]){
        // Record the original retained field twice even when the current UI
        // element has changed. No setter or further key is authorized here.
        pump(.10);
        r[@"unconfirmedBindingReadback"]=documentFocusedAttributes(target,original,reader,&field,NO);
        r[@"unconfirmedBindingWindow"]=yellowSample(target,original,reader);
        return r;
    }
    NSDictionary *opening=yellowSample(target,original,reader);
    r[@"opening"]=opening;
    if(homeHideHiddenFocus(opening,target)!=2||![opening[@"fixture"][@"firstResponderIsDocumentInput"] isEqual:@YES]||
       ![opening[@"fixture"][@"key"] isEqual:@YES]||!parkedOwnerCountsMatch(key[@"after"],yellowCounts())||
       !ownerMatches(target)||!fixtureConsoleAvailable()||yellowNow()>=deadline)return r;
    r[@"setAttempts"]=@1;
    r[@"writeStart"]=@(yellowNow());
    AXError write=AXUIElementSetAttributeValue((__bridge AXUIElementRef)field,kAXFocusedAttribute,kCFBooleanFalse);
    r[@"writeResult"]=@(write);
    NSMutableArray *rows=[NSMutableArray array];
    r[@"after"]=rows;
    int state=0;
    for(int i=0;i<2;i++) {
        pump(.10);
        NSDictionary *attr=documentFocusedAttributes(target,original,reader,&field,NO);
        NSDictionary *sample=yellowSample(target,original,reader);
        [rows addObject:@{@"attributes":attr,@"sample":sample}];
        int next=homeHideHiddenFocus(sample,target);
        if(!next||(i&&next!=state)||![attr[@"originalResponder"][@"available"] isEqual:@YES]||
           (i&&[sample[@"fixture"][@"uptime"] doubleValue]<=[rows[0][@"sample"][@"fixture"][@"uptime"] doubleValue])) {
            r[@"outcome"]=@"postWriteFocusUnconfirmed";return r;
        }
        state=next;
    }
    if(!parkedOwnerCountsMatch(key[@"after"],yellowCounts())||yellowNow()>=deadline)return r;
    NSDictionary *routing=sendYellowKey(target,YES,state==1,original,reader);
    r[@"afterWriteRouting"]=routing;
    if(![routing[@"verified"] isEqual:@YES]||![routing[@"appDeliveries"] isEqual:@1]) {
        r[@"outcome"]=@"postWriteRoutingUnconfirmed";return r;
    }
    if([routing[@"receiverWindows"] isEqual:@[target[@"number"]]]&&[routing[@"appUnassignedDeliveries"] isEqual:@0]) {
        r[@"outcome"]=@"hiddenOriginalStillReceivesAfterResponderWrite";r[@"observed"]=@YES;
    } else if([routing[@"receiverWindows"] isEqual:@[]]&&[routing[@"appUnassignedDeliveries"] isEqual:@1]) {
        r[@"outcome"]=@"originalAppReceivedWithoutWindowAfterResponderWrite";r[@"observed"]=@YES;
    }
    return r;
}
