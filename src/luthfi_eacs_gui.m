#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>

// Nearby Recovery helper: one audited command per connection.
// Supported commands: NeRDCommandEACS (erase) and NeRDCommandReboot.
static id client;
static BOOL done=NO, prompted=NO;
static unsigned stepCount=0;
static int result=1;
static Class baseClass;
static BOOL authProbe=NO;
static BOOL bleOnly=NO;
static BOOL eacsMode=NO, rebootMode=NO, commandSent=NO, configValidated=NO, eventRegistered=NO;
static NSString *selectedCommand=nil;
static void sendCommandIfReady(void);

static BOOL reviewedConfig(id config) {
    BOOL knownIntent = [config[@"NeRDIntent"] isEqual:@"NeRDIntentRecoveryMenu"] ||
                       [config[@"NeRDIntent"] isEqual:@"NeRDIntentRecovery"];
    return [config isKindOfClass:[NSDictionary class]] && knownIntent &&
           [config[@"NeRDSupportsMessaging"] isEqual:@YES] &&
           [config[@"NeRDSupportsOOBMessaging"] isEqual:@YES] &&
           [config[@"NeRDVersionKey"] isEqual:@2] &&
           [config[@"NeRDSupportsEACS"] isEqual:@NO];
}

static BOOL allowedMessage(id eventID, id message) {
    NSString *command = selectedCommand ?: @"NeRDCommandEACS";
    return [eventID isEqual:@"osrEventID"] && [message isEqual:@{@"NeRDCommand":command}];
}

static int selftest(void) {
    NSMutableDictionary *config=[@{@"NeRDIntent":@"NeRDIntentRecoveryMenu",@"NeRDSupportsMessaging":@YES,@"NeRDSupportsOOBMessaging":@YES,@"NeRDVersionKey":@2,@"NeRDSupportsEACS":@NO} mutableCopy];
    if(!reviewedConfig(config) || reviewedConfig(nil) || reviewedConfig(@"invalid"))return 1;
    for(NSString *key in config.allKeys) {
        NSMutableDictionary *missing=[config mutableCopy];[missing removeObjectForKey:key];
        if(reviewedConfig(missing))return 1;
    }
    config[@"NeRDIntent"]=@"NeRDIntentRecovery";if(!reviewedConfig(config))return 1;
    config[@"NeRDIntent"]=@"NeRDIntentUnknown";if(reviewedConfig(config))return 1;
    if(!allowedMessage(@"osrEventID",@{@"NeRDCommand":@"NeRDCommandEACS"}))return 1;
    for(NSString *command in @[@"NeRDCommandRecover",@"NeRDCommandReboot",@"NeRDOOBCommandSelectSU"]) {
        if(selectedCommand && [command isEqual:selectedCommand]) continue;
        if(allowedMessage(@"osrEventID",@{@"NeRDCommand":command}))return 1;
    }
    if(allowedMessage(@"other",@{@"NeRDCommand":@"NeRDCommandEACS"}) ||
       allowedMessage(@"osrEventID",@{@"NeRDCommand":@"NeRDCommandEACS",@"extra":@YES}))return 1;
    puts("Offline config/command guard tests passed; no SetupKit load or device access.");return 0;
}

static void Obj(id o, NSString *s, id v) { ((void(*)(id,SEL,id))objc_msgSend)(o,NSSelectorFromString(s),v); }
static void Int(id o, NSString *s, int v) { ((void(*)(id,SEL,int))objc_msgSend)(o,NSSelectorFromString(s),v); }
static void Bool(id o, NSString *s, BOOL v) { ((void(*)(id,SEL,BOOL))objc_msgSend)(o,NSSelectorFromString(s),v); }
static id Get(id o, NSString *s) { return ((id(*)(id,SEL))objc_msgSend)(o,NSSelectorFromString(s)); }

static void finish(int status, NSString *reason) {
    if(done) return;
    done=YES; result=status;
    fprintf(stderr,"%s\n",reason.UTF8String);
    if(client) ((void(*)(id,SEL))objc_msgSend)(client,NSSelectorFromString(@"invalidate"));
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

static void guardedBusinessEvent(id self, SEL sel, id eventID, id message, id options, id completion) {
    if(done || !configValidated || !eventRegistered || commandSent || !allowedMessage(eventID,message)) {
        fprintf(stderr,"Blocked unexpected/repeated application command.\n");_exit(1);
    }
    commandSent=YES;
    if(rebootMode) fprintf(stderr,"Submitting Reboot command.\n");
    else fprintf(stderr,"Submitting ONE experimental EACS command. No retry or recovery fallback.\n");
    struct objc_super info={self,baseClass};
    ((void(*)(struct objc_super *,SEL,id,id,id,id))objc_msgSendSuper)(&info,sel,eventID,message,options,completion);
}

static void sendCommandIfReady(void) {
    if(done || !configValidated || !eventRegistered || commandSent)return;
    void (^completion)(NSError *)=^(NSError *error){
        if(error)finish(1,@"Command transport error: outcome uncertain; do NOT retry automatically.");
        else if(rebootMode)fprintf(stderr,"Reboot transport accepted; waiting for device status.\n");
        else fprintf(stderr,"EACS transport accepted; waiting for device status, not proof of erase.\n");
    };
    ((void(*)(id,SEL,id,id,id,id))objc_msgSend)(client,
        NSSelectorFromString(@"sendEventID:eventMessage:options:completionHandler:"),
        @"osrEventID",@{@"NeRDCommand":(selectedCommand ?: @"NeRDCommandEACS")},nil,completion);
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
      @"SKSetupClient":@[@"setPeerDevice:",@"setSetupType:",@"setPasswordType:",@"setSkipWifi:",@"skipWifi",@"setClientConfig:",@"setDispatchQueue:",@"setControlFlags:",@"setConditionalPersistent:",@"setPersistentPairing:",@"setReversePairing:",@"setEventHandler:",@"setAuthPromptHandler:",@"setAuthCompletionHandler:",@"setOverallCompletionHandler:",@"registerEventID:options:eventHandler:completionHandler:",@"sendEventID:eventMessage:options:completionHandler:",@"activateWithCompletion:",@"tryPassword:",@"invalidate",@"_addStep:"]};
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
    if(argc==2 && strcmp(argv[1],"--selftest")==0)return selftest();
    eacsMode=argc==4 && strcmp(argv[1],"--execute-eacs")==0 && strcmp(argv[3],"--ack-unsupported-erase")==0;
    rebootMode=argc==4 && strcmp(argv[1],"--reboot")==0 && strcmp(argv[3],"--ack-unsupported-reboot")==0;
    selectedCommand = eacsMode ? @"NeRDCommandEACS" : (rebootMode ? @"NeRDCommandReboot" : nil);
    BOOL connect=eacsMode||rebootMode;
    BOOL bleConfig=connect;
    bleOnly=connect;
    authProbe=NO;
    BOOL check=argc==1 || (argc==2 && strcmp(argv[1],"--check")==0);
    if(!connect&&!check) {
      fprintf(stderr,"Usage: luthfi_eacs_gui --check | --selftest | --execute-eacs <UUID> --ack-unsupported-erase | --reboot <UUID> --ack-unsupported-reboot\n");
      return 2;
    }
    NSUUID *uuid=connect?[[NSUUID alloc] initWithUUIDString:@(argv[2])]:nil;
    if(connect&&!uuid){fprintf(stderr,"Invalid UUID; no connection attempted.\n");return 2;}
    if(!dlopen("/System/Library/PrivateFrameworks/SetupKit.framework/SetupKit",RTLD_LAZY|RTLD_LOCAL)) {
      fprintf(stderr,"Cannot load SetupKit.\n");return 1;
    }
    if(!checkMethods())return 1;
    if(check){puts("Metadata only; no client instantiated, scan, or connection performed.");return 0;}

    const char *envCode = getenv("NEARD_PAIRING_CODE");
    baseClass=NSClassFromString(@"SKSetupClient");
    Class probeClass=objc_allocateClassPair(baseClass,"LocalOneEACSClient",0);
    Method add=class_getInstanceMethod(baseClass,NSSelectorFromString(@"_addStep:"));
    if(!probeClass||!class_addMethod(probeClass,NSSelectorFromString(@"_addStep:"),(IMP)onlyBasicStep,method_getTypeEncoding(add)))return 1;
    SEL business=NSSelectorFromString(@"sendEventID:eventMessage:options:completionHandler:");
    Method businessMethod=class_getInstanceMethod(baseClass,business);
    if(!businessMethod || !class_addMethod(probeClass,business,(IMP)guardedBusinessEvent,method_getTypeEncoding(businessMethod)))return 1;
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
        if(!reviewedConfig(config)) {
          finish(1,@"Device configuration differs from reviewed conditions; no command sent.");return;
        }
        configValidated=YES;
        if([config isKindOfClass:[NSDictionary class]]) {
          NSError *err=nil;
          NSMutableDictionary *summary=[NSMutableDictionary dictionary];
          for(NSString *key in @[@"NeRDVersionKey",@"NeRDIntent",@"NeRDSupportsMessaging",@"NeRDSupportsOOBMessaging",@"NeRDSupportsEACS"]) {
            id value=config[key];
            if([value isKindOfClass:[NSString class]]||[value isKindOfClass:[NSNumber class]])summary[key]=value;
          }
          NSData *plist=[NSPropertyListSerialization dataWithPropertyList:summary format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
          if(plist){fwrite(plist.bytes,1,plist.length,stdout);fflush(stdout);}
          else {finish(1,@"Configuration serialization failed; no command sent.");return;}
        } else {finish(1,@"Unexpected BasicConfig type.");return;}
        sendCommandIfReady();
      } else fprintf(stderr,"Setup event class: %s\n",NSStringFromClass([event class]).UTF8String);
    });

    Obj(client,@"setAuthPromptHandler:",^(int passwordType,unsigned flags,int throttle){
      (void)flags;
      if(done)return;
      if(prompted||throttle>0||throttle < -1||passwordType!=2){finish(1,@"Unexpected/repeated/throttled authentication prompt; stopping.");return;}
      prompted=YES;
      if(authProbe) {
        fprintf(stderr,"Authentication challenge reached. No pairing code will be submitted. Observe the intended iPhone/iPad screen now; disconnecting in 20 seconds.\n");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(0,@"Authentication-only probe finished without submitting a code.");});
        return;
      }
      fprintf(stdout,"AUTH_PROMPT_REQUIRED\n");
      fflush(stdout);
      fprintf(stderr,"Authentication challenge reached. Observe the intended iPhone/iPad screen now; waiting for the six-digit code from the app.\n");
      if(envCode) {
        NSString *code=[NSString stringWithUTF8String:envCode];
        BOOL valid=code.length==6 && [code rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location==NSNotFound;
        if(!valid){finish(1,@"Invalid pairing code format; stopping.");return;}
        fprintf(stderr,"Pairing code submitted.\n");
        Obj(client,@"tryPassword:",code);
        return;
      }
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        char line[32]={0};
        if(!fgets(line,(int)sizeof(line),stdin)){
          dispatch_async(dispatch_get_main_queue(),^{finish(1,@"No pairing code received from the app; stopping.");});
          return;
        }
        NSString *code=[NSString stringWithUTF8String:line];
        code=[code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        BOOL valid=code.length==6 && [code rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location==NSNotFound;
        dispatch_async(dispatch_get_main_queue(),^{
          if(done)return;
          if(!valid){finish(1,@"Invalid pairing code format; stopping.");return;}
          fprintf(stderr,"Pairing code submitted.\n");
          Obj(client,@"tryPassword:",code);
        });
      });
    });

    Obj(client,@"setAuthCompletionHandler:",^(NSError *error){
      if(error)finish(1,@"Pairing failed; no retry.");
      else if(rebootMode)fprintf(stderr,"Pairing succeeded; validating BasicConfig before the reboot command.\n");
      else fprintf(stderr,"Pairing succeeded; validating BasicConfig before the authorized erase.\n");
    });

    Obj(client,@"setOverallCompletionHandler:",^(NSError *error){
      if(done)return;
      if(error){
        if(rebootMode && commandSent){finish(0,@"Connection dropped (expected behavior when device reboots).");return;}
        finish(1,[NSString stringWithFormat:@"Setup ended (%@ %ld); command outcome may be uncertain. No retry.",error.domain,(long)error.code]);
      }
      else if(!configValidated)finish(1,@"Setup completed without validated BasicConfig; no command sent.");
      else fprintf(stderr,"Local setup steps completed; waiting for command status.\n");
    });

    void (^messageHandler)(id,id,id)=^(id eventID,id message,id options){
      (void)options;
      if(done || ![eventID isEqual:@"osrEventID"] || ![message isKindOfClass:[NSDictionary class]])return;
      id state=message[@"NeRDState"];
      if(![state isKindOfClass:[NSString class]])return;
      fprintf(stderr,"Device state: %s\n",[state UTF8String]);
      if(rebootMode) {
        if([state isEqual:@"NeRDStateSuccess"] || [state isEqual:@"NeRDStateRebootSuccess"]) {
          if(!commandSent){finish(1,@"Unexpected status before our command; stopping.");return;}
          fprintf(stderr,"Device is rebooting. Connection will drop. Marking as successful.\n");
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(0,@"Reboot command successful. Device is restarting.");});
        } else if([state isEqual:@"NeRDStateFailed"]) finish(1,@"Reboot failed or cancelled");
        else finish(1,@"Unexpected device state; stopping without further commands.");
        return;
      }
      if([state isEqual:@"NeRDStateEACSSuccess"]) {
        if(!commandSent){finish(1,@"Unexpected status before our command; stopping.");return;}
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(0,@"Device reports EACS marking success. Verify erase and OS version after reboot.");});
      } else if([state isEqual:@"NeRDStateEACSFailed"])finish(1,@"Device reports EACS failed. No fallback command sent.");
      else finish(1,@"Unexpected device state; stopping without further commands.");
    };

    void (^registered)(NSError *)=^(NSError *error){
      if(error){finish(1,@"Could not register local status receiver; no command sent.");return;}
      eventRegistered=YES;sendCommandIfReady();
    };
    ((void(*)(id,SEL,id,id,id,id))objc_msgSend)(client,NSSelectorFromString(@"registerEventID:options:eventHandler:completionHandler:"),@"osrEventID",nil,messageHandler,registered);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(1,@"Deadline reached; disconnecting.");});
    fprintf(stderr,"Connecting only to explicitly selected UUID %s. No automatic device selection.\n",uuid.UUIDString.UTF8String);
    NSString *activation=bleOnly?@"_activateBLEWithCompletion:":@"activateWithCompletion:";
    if(![client respondsToSelector:NSSelectorFromString(activation)])return 1;
    if(bleConfig) {
      if(![client respondsToSelector:NSSelectorFromString(@"_prepareSteps")])return 1;
      ((void(*)(id,SEL))objc_msgSend)(client,NSSelectorFromString(@"_prepareSteps"));
      if(stepCount!=1) {fprintf(stderr,"Expected exactly one BasicConfig step; exiting.\n");return 1;}
    }
    Obj(client,activation,^(NSError *error){if(error)finish(1,[NSString stringWithFormat:@"Activation failed (%@ %ld); stopping.",error.domain,(long)error.code]);});
    CFRunLoopRun();
    return result;
  }
}
