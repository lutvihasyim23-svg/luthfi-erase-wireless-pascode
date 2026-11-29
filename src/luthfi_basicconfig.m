#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <unistd.h>
#include <string.h>

// Research prototype: explicit one-peer BasicConfig exchange only.
// No application event registration or application command transmission.
static id client;
static BOOL done=NO, prompted=NO;
static unsigned stepCount=0;
static int result=1;
static Class baseClass;
static BOOL authProbe=NO;
static BOOL bleOnly=NO;
static void Obj(id o, NSString *s, id v) { ((void(*)(id,SEL,id))objc_msgSend)(o,NSSelectorFromString(s),v); }
static void Int(id o, NSString *s, int v) { ((void(*)(id,SEL,int))objc_msgSend)(o,NSSelectorFromString(s),v); }
static void Bool(id o, NSString *s, BOOL v) { ((void(*)(id,SEL,BOOL))objc_msgSend)(o,NSSelectorFromString(s),v); }
static id Get(id o, NSString *s) { return ((id(*)(id,SEL))objc_msgSend)(o,NSSelectorFromString(s)); }
static void finish(int status, NSString *reason) {
    if(done) return;
    done=YES; result=status;
    fprintf(stderr,"%s\n",reason.UTF8String);
    if(client) ((void(*)(id,SEL))objc_msgSend)(client,NSSelectorFromString(@"invalidate"));
    // Let the client's queued invalidation run before terminating the main loop.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{CFRunLoopStop(CFRunLoopGetMain());});
}
static void onlyBasicStep(id self, SEL sel, id step) {
    if(done) return;
    if(![NSStringFromClass([step class]) isEqualToString:@"SKStepBasicConfigClient"] || ++stepCount!=1) {
        fprintf(stderr,"Rejected unexpected/additional setup step; terminating before transport activation.\n");
        _exit(1);
    }
    struct objc_super superInfo={self,baseClass};
    ((void(*)(struct objc_super *,SEL,id))objc_msgSendSuper)(&superInfo,sel,step);
}
static void blockBusinessEvent(id self, SEL sel, id eventID, id message, id options, id completion) {
    (void)self;(void)sel;(void)eventID;(void)message;(void)options;(void)completion;
    fprintf(stderr,"Blocked application event; terminating.\n");_exit(1);
}
static BOOL guardedRunSteps(id self, SEL sel) {
    if(authProbe) {fprintf(stderr,"Authentication-only mode blocks all configuration steps; exiting.\n");_exit(1);}
    struct objc_super superInfo={self,baseClass};
    return ((BOOL(*)(struct objc_super *,SEL))objc_msgSendSuper)(&superInfo,sel);
}
static BOOL checkMethods(void) {
    NSDictionary *requirements=@{
      @"SKDevice":@[@"setIdentifier:"],
      @"SKEventBasicConfigUpdated":@[@"basicConfig"],
      @"SKSetupClient":@[@"setPeerDevice:",@"setSetupType:",@"setPasswordType:",@"setSkipWifi:",@"skipWifi",@"setClientConfig:",@"setDispatchQueue:",@"setControlFlags:",@"setConditionalPersistent:",@"setPersistentPairing:",@"setReversePairing:",@"setEventHandler:",@"setAuthPromptHandler:",@"setAuthCompletionHandler:",@"setOverallCompletionHandler:",@"activateWithCompletion:",@"tryPassword:",@"invalidate",@"_addStep:"]};
    BOOL ok=YES;
    for(NSString *name in requirements) {
      Class c=NSClassFromString(name);
      for(NSString *s in requirements[name]) {
        Method m=c ? class_getInstanceMethod(c,NSSelectorFromString(s)):NULL;
        printf("%s %s %s\n",name.UTF8String,s.UTF8String,m?method_getTypeEncoding(m):"MISSING");
        if(!m) ok=NO;
      }
    }
    fflush(stdout); return ok;
}
int main(int argc,const char *argv[]) {
 @autoreleasepool {
    BOOL bleConfig=argc==3 && strcmp(argv[1],"--ble-basicconfig")==0;
    bleOnly=argc==3 && (strcmp(argv[1],"--ble-auth-probe")==0 || bleConfig);
    authProbe=argc==3 && (strcmp(argv[1],"--auth-probe")==0 || strcmp(argv[1],"--ble-auth-probe")==0);
    BOOL connect=argc==3 && (strcmp(argv[1],"--connect")==0 || authProbe || bleConfig);
    BOOL check=argc==1 || (argc==2 && strcmp(argv[1],"--check")==0);
    if(!connect&&!check) {fprintf(stderr,"Usage: luthfi_basicconfig --check | --ble-auth-probe <UUID> | --ble-basicconfig <UUID> | --auth-probe <UUID> | --connect <UUID>\n");return 2;}
    NSUUID *uuid=connect?[[NSUUID alloc] initWithUUIDString:@(argv[2])]:nil;
    if(connect&&!uuid){fprintf(stderr,"Invalid UUID; no connection attempted.\n");return 2;}
    if(!dlopen("/System/Library/PrivateFrameworks/SetupKit.framework/SetupKit",RTLD_LAZY|RTLD_LOCAL)) {fprintf(stderr,"Cannot load SetupKit.\n");return 1;}
    if(!checkMethods())return 1;
    if(check){puts("Metadata only; no client instantiated, scan, or connection performed.");return 0;}
    if(!isatty(STDIN_FILENO)){fprintf(stderr,"Interactive terminal required for pairing code.\n");return 2;}
    baseClass=NSClassFromString(@"SKSetupClient");
    Class probeClass=objc_allocateClassPair(baseClass,"LocalBasicConfigOnlyClient",0);
    Method add=class_getInstanceMethod(baseClass,NSSelectorFromString(@"_addStep:"));
    if(!probeClass||!class_addMethod(probeClass,NSSelectorFromString(@"_addStep:"),(IMP)onlyBasicStep,method_getTypeEncoding(add)))return 1;
    SEL business=NSSelectorFromString(@"sendEventID:eventMessage:options:completionHandler:");
    Method businessMethod=class_getInstanceMethod(baseClass,business);
    if(!businessMethod || !class_addMethod(probeClass,business,(IMP)blockBusinessEvent,method_getTypeEncoding(businessMethod)))return 1;
    SEL runSteps=NSSelectorFromString(@"_runSteps");
    Method runMethod=class_getInstanceMethod(baseClass,runSteps);
    if(!runMethod || !class_addMethod(probeClass,runSteps,(IMP)guardedRunSteps,method_getTypeEncoding(runMethod)))return 1;
    objc_registerClassPair(probeClass);
    client=[[probeClass alloc] init];
    id device=[[NSClassFromString(@"SKDevice") alloc] init];
    Obj(device,@"setIdentifier:",uuid.UUIDString);
    Obj(client,@"setPeerDevice:",device);
    Obj(client,@"setDispatchQueue:",dispatch_get_main_queue());
    Int(client,@"setSetupType:",1); Int(client,@"setPasswordType:",2);
    // controlFlags=0 chooses BLE in the audited flow, with no NAN/OOB handler.
    Int(client,@"setControlFlags:",0);
    Bool(client,@"setSkipWifi:",YES);
    Bool(client,@"setPersistentPairing:",NO);
    Bool(client,@"setConditionalPersistent:",NO);
    Bool(client,@"setReversePairing:",NO);
    if(!((BOOL(*)(id,SEL))objc_msgSend)(client,NSSelectorFromString(@"skipWifi")))return 1;
    Obj(client,@"setClientConfig:",@{@"NeRDVersionKey":@2,@"NeRDSupportsMessaging":@YES,@"NeRDSupportsOOBMessaging":@YES});
    Obj(client,@"setEventHandler:",^(id event){
      if(done)return;
      if([event isKindOfClass:NSClassFromString(@"SKEventBasicConfigUpdated")]) {
        id config=Get(event,@"basicConfig");
        finish(0,@"BasicConfig received; invalidating immediately.");
        if([config isKindOfClass:[NSDictionary class]]) {
          NSError *err=nil;
          NSMutableDictionary *summary=[NSMutableDictionary dictionary];
          for(NSString *key in @[@"NeRDVersionKey",@"NeRDIntent",@"NeRDSupportsMessaging",@"NeRDSupportsOOBMessaging",@"NeRDSupportsEACS"]) {
            id value=config[key];
            if([value isKindOfClass:[NSString class]]||[value isKindOfClass:[NSNumber class]])summary[key]=value;
          }
          NSData *plist=[NSPropertyListSerialization dataWithPropertyList:summary format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
          if(plist){fwrite(plist.bytes,1,plist.length,stdout);fflush(stdout);}
          else {result=1;fprintf(stderr,"Configuration serialization failed: %s\n",err.localizedDescription.UTF8String);}
        } else {result=1;fprintf(stderr,"Unexpected BasicConfig type.\n");}
      } else fprintf(stderr,"Setup event class: %s\n",NSStringFromClass([event class]).UTF8String);
    });
    Obj(client,@"setAuthPromptHandler:",^(int passwordType,unsigned flags,int throttle){
      (void)flags;
      if(done)return;
      if(prompted||throttle>0||throttle < -1||passwordType!=2){finish(1,@"Unexpected/repeated/throttled authentication prompt; stopping.");return;}
      prompted=YES;
      if(authProbe) {
        fprintf(stderr,"Authentication challenge reached. No pairing code will be submitted. Observe the intended iPad screen now; disconnecting in 20 seconds.\n");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(0,@"Authentication-only probe finished without submitting a code.");});
        return;
      }
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        char *input=getpass("Enter the six-digit code displayed on the specified device: ");
        NSString *code=input?[[NSString alloc] initWithUTF8String:input]:nil;
        if(input)memset(input,0,strlen(input));
        BOOL valid=code.length==6 && [code rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location==NSNotFound;
        dispatch_async(dispatch_get_main_queue(),^{if(done)return;if(!valid){finish(1,@"Invalid pairing code format; stopping.");return;}Obj(client,@"tryPassword:",code);});
      });
    });
    Obj(client,@"setAuthCompletionHandler:",^(NSError *error){if(error)finish(1,@"Pairing failed; no retry.");else fprintf(stderr,"Pairing succeeded; waiting only for BasicConfig.\n");});
    Obj(client,@"setOverallCompletionHandler:",^(NSError *error){if(!done)finish(1,error?[NSString stringWithFormat:@"Setup ended with error (%@ %ld).",error.domain,(long)error.code]:@"Setup ended without BasicConfig; stopping.");});
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(1,@"Deadline reached; disconnecting.");});
    fprintf(stderr,"Connecting only to explicitly selected UUID %s. No automatic device selection.\n",uuid.UUIDString.UTF8String);
    NSString *activation=bleOnly?@"_activateBLEWithCompletion:":@"activateWithCompletion:";
    if(![client respondsToSelector:NSSelectorFromString(activation)])return 1;
    if(bleConfig) {
      if(![client respondsToSelector:NSSelectorFromString(@"_prepareSteps")])return 1;
      ((void(*)(id,SEL))objc_msgSend)(client,NSSelectorFromString(@"_prepareSteps"));
      if(stepCount!=1) {fprintf(stderr,"Expected exactly one BasicConfig step; exiting.\n");return 1;}
    }
    // BLE auth-only skips all setup-step preparation and cannot submit a password.
    Obj(client,activation,^(NSError *error){if(error)finish(1,[NSString stringWithFormat:@"Activation failed (%@ %ld); stopping.",error.domain,(long)error.code]);});
    CFRunLoopRun();
    return result;
 }
}
