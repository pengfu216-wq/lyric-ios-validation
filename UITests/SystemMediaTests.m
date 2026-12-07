// Simulator-only observer of the OS media service. This file is in the UI test
// runner only. The application uses AVAudioSession and MediaPlayer public APIs.
#import <XCTest/XCTest.h>
#import <TargetConditionals.h>
#import <dlfcn.h>

#if TARGET_OS_SIMULATOR
@interface SystemMediaTests : XCTestCase
@end

@implementation SystemMediaTests
- (void)testSystemMediaServiceReceivesTrackAndRoutesCommands {
    self.continueAfterFailure = NO;
    XCUIApplication *app = [XCUIApplication new];
    [app launch];
    [app.buttons[@"进入歌曲搜索"] tap];
    XCUIElement *field = app.searchFields.firstMatch;
    [field tap]; [field typeText:@"Hello (BPM) 2024\n"];
    XCUIElement *cell = [app.cells containingType:XCUIElementTypeStaticText identifier:@"Hello (BPM) 2024"].firstMatch;
    XCTAssertTrue([cell.buttons[@"coverPlay"] waitForExistenceWithTimeout:45]);
    [cell.buttons[@"coverPlay"] tap]; [cell.staticTexts[@"Hello (BPM) 2024"] tap];
    XCUIElement *clock = app.staticTexts[@"elapsed"];
    NSPredicate *started = [NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary *bindings) {
        return [clock.label hasPrefix:@"0:"] && ![clock.label hasPrefix:@"0:00"];
    }];
    [self expectationForPredicate:started evaluatedWithObject:clock handler:nil];
    [self waitForExpectationsWithTimeout:60 handler:nil];
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];

    void *framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    XCTAssertNotEqual(framework, NULL);
    typedef void (*ReadInfo)(dispatch_queue_t, void (^)(NSDictionary *));
    typedef Boolean (*SendCommand)(int, NSDictionary *);
    ReadInfo readInfo = (ReadInfo)dlsym(framework,"MRMediaRemoteGetNowPlayingInfo");
    SendCommand sendCommand = (SendCommand)dlsym(framework,"MRMediaRemoteSendCommand");
    XCTAssertNotEqual(readInfo, NULL); XCTAssertNotEqual(sendCommand, NULL);

    XCTestExpectation *found = [self expectationWithDescription:@"System reports the test track"];
    readInfo(dispatch_get_main_queue(), ^(NSDictionary *info){
        XCTAssertEqualObjects(info[@"kMRMediaRemoteNowPlayingInfoTitle"], @"Hello (BPM) 2024");
        XCTAssertTrue([info[@"kMRMediaRemoteNowPlayingInfoArtist"] length] > 0);
        XCTAssertTrue([info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue] > 150);
        [found fulfill];
    });
    [self waitForExpectationsWithTimeout:15 handler:nil];

    // The consumer runs in a different process from the application. Verify both
    // commands by observing the app after the OS delivers each background event.
    sendCommand(1,nil);
    [NSThread sleepForTimeInterval:2]; [app activate];
    XCTAssertEqualObjects(app.buttons[@"transport"].label,@"开始播放");
    NSString *paused = clock.label;
    [NSThread sleepForTimeInterval:2]; XCTAssertEqualObjects(paused,clock.label);
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    sendCommand(0,nil);
    [NSThread sleepForTimeInterval:4]; [app activate];
    XCTAssertEqualObjects(app.buttons[@"transport"].label,@"暂停");
    XCTAssertNotEqualObjects(paused,clock.label);
    NSLog(@"System media service verified metadata, remote pause and remote play");
    dlclose(framework);
}
@end
#endif
