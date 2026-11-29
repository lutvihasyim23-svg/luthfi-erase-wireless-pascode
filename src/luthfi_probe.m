#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>

// Observation-only fallback. No connection, pairing, private SetupKit execution,
// GATT access, network setup, or application protocol messages are implemented.
// --check does not construct CBCentralManager or request Bluetooth access.
static NSDictionary *recoveryFields(NSData *data) {
    const uint8_t *b=data.bytes;
    if(data.length<2 || b[0]!=0x4c || b[1]!=0) return nil;
    NSDictionary *match=nil;
    for(NSUInteger pos=2;pos<data.length;) {
        if(data.length-pos<2) return nil;
        uint8_t type=b[pos++], length=b[pos++];
        if(length>data.length-pos) return nil;
        if(type==0x0f && length>=3 && b[pos+1]==0x25) {
            if((b[pos]&0x80) && length<5) return nil;
            match=@{@"actionType":@37,@"actionFlags":@(b[pos]),@"actionLength":@(length)};
        }
        pos+=length;
    }
    return match;
}
@interface LuthfiObserver : NSObject <CBCentralManagerDelegate>
@property(nonatomic,strong) CBCentralManager *central;
@property(nonatomic,strong) NSMutableSet<NSString *> *seen;
@property(nonatomic,assign) BOOL all;
@property(nonatomic,assign) BOOL nerd;
@property(nonatomic,assign) NSUInteger received;
@end
@implementation LuthfiObserver
- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    if (central.state == CBManagerStatePoweredOn) {
        fprintf(stderr, "Observing BLE advertisements; no connection will be made.\n");
        [central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey:@NO}];
    } else if (central.state == CBManagerStateUnauthorized || central.state == CBManagerStateUnsupported) {
        fprintf(stderr, "Bluetooth unavailable (state=%ld). No bypass attempted.\n", (long)central.state);
        CFRunLoopStop(CFRunLoopGetMain());
    } else {
        fprintf(stderr, "Bluetooth state=%ld; waiting within deadline.\n", (long)central.state);
    }
}
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)peripheral
    advertisementData:(NSDictionary<NSString *,id> *)advertisementData RSSI:(NSNumber *)RSSI {
    NSData *data = advertisementData[CBAdvertisementDataManufacturerDataKey];
    self.received++;
    const uint8_t *bytes = data.bytes;
    BOOL apple = data.length >= 2 && bytes[0] == 0x4c && bytes[1] == 0x00;
    if (!self.all && !apple) return;
    NSDictionary *fields=recoveryFields(data);
    if(self.nerd && !fields) return;
    NSString *identifier = peripheral.identifier.UUIDString;
    if ([self.seen containsObject:identifier]) return;
    [self.seen addObject:identifier];
    NSMutableArray *services = [NSMutableArray array];
    for (CBUUID *uuid in advertisementData[CBAdvertisementDataServiceUUIDsKey] ?: @[]) [services addObject:uuid.UUIDString];
    NSMutableDictionary *record = [@{
        @"observation": self.nerd ? @"osrecovery_candidate_identity_unconfirmed" : @"advertisement_only_not_recovery_identification",
        @"identifier": identifier,
        @"localName": advertisementData[CBAdvertisementDataLocalNameKey] ?: @"",
        @"rssi": RSSI ?: @0,
        @"appleManufacturer": @(apple),
        @"manufacturerLength": @(data.length),
        @"serviceUUIDs": services
    } mutableCopy];
    if(fields) [record addEntriesFromDictionary:fields];
    NSData *json = [NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:nil];
    if (json) { fwrite(json.bytes,1,json.length,stdout); fputc('\n',stdout); fflush(stdout); }
}
@end
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if(argc==2 && strcmp(argv[1],"--test-parser")==0) {
            const uint8_t cases[][10]={{0x4c,0,0xf,3,0x40,0x25,0},{0x4c,0,0xf,5,0x80,0x25,1,2,3},{0x4c,0,0xf,5,0x40,0x25,0},{0x4c,0,0xf,2,0x40,0x25},{0x4c,0,0xf,3,0x40,0x27,0},{0x4c,0,0xf,3,0x40,0x25,0,1},{0x4c,0,0xf,3,0x80,0x25,0},{0x4d,0,0xf,3,0x40,0x25,0}};
            const NSUInteger lengths[]={7,9,7,6,7,8,7,7};
            for(NSUInteger i=0;i<8;i++) if((recoveryFields([NSData dataWithBytes:cases[i] length:lengths[i]])!=nil)!=(i<2)) {fprintf(stderr,"Parser case %lu failed\n",(unsigned long)i);return 1;}
            puts("8 parser boundary/filter cases passed; Bluetooth not initialized.");return 0;
        }
        if (argc == 1 || (argc == 2 && strcmp(argv[1], "--check") == 0)) {
            puts("Build OK. Observation-only prototype. Bluetooth has NOT been initialized.");
            puts("Usage: luthfi_probe --scan [--seconds 1..120] [--all | --nerd]");
            puts("Default scan lists Apple manufacturer advertisements; it cannot certify a recovery candidate or query serverConfig.");
            return 0;
        }
        if (strcmp(argv[1], "--scan") != 0) { fprintf(stderr,"Expected --check or --scan.\n"); return 2; }
        unsigned seconds = 20; BOOL all = NO, nerd=NO;
        for (int i=2;i<argc;i++) {
            if (strcmp(argv[i],"--all")==0) all=YES;
            else if(strcmp(argv[i],"--nerd")==0) nerd=YES;
            else if (strcmp(argv[i],"--seconds")==0 && i+1<argc) {
                char *end=NULL; unsigned long value=strtoul(argv[++i],&end,10);
                if (!end || *end || value<1 || value>120) { fprintf(stderr,"seconds must be 1..120.\n"); return 2; }
                seconds=(unsigned)value;
            } else { fprintf(stderr,"Unknown or incomplete option.\n"); return 2; }
        }
        LuthfiObserver *observer = [LuthfiObserver new];
        observer.seen=[NSMutableSet set]; observer.all=all; observer.nerd=nerd;
        observer.central=[[CBCentralManager alloc] initWithDelegate:observer queue:dispatch_get_main_queue()
            options:@{CBCentralManagerOptionShowPowerAlertKey:@NO}];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if(observer.central.state==CBManagerStatePoweredOn) [observer.central stopScan];
            fprintf(stderr,"Observation deadline reached; scan stopped. Received=%lu emitted=%lu\n",(unsigned long)observer.received,(unsigned long)observer.seen.count);
            CFRunLoopStop(CFRunLoopGetMain());
        });
        CFRunLoopRun();
        if(observer.central.state==CBManagerStatePoweredOn) [observer.central stopScan]; observer.central.delegate=nil;
    }
    return 0;
}
