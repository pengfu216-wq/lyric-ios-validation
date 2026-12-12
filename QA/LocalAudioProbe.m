#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

@interface AudioProbe : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) AVAudioPlayer *player;
@end

@implementation AudioProbe
- (void)publish {
    MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo = @{
        MPMediaItemPropertyTitle: @"Local Audio Probe",
        MPMediaItemPropertyArtist: @"Lyric QA",
        MPMediaItemPropertyPlaybackDuration: @(self.player.duration),
        MPNowPlayingInfoPropertyElapsedPlaybackTime: @(self.player.currentTime),
        MPNowPlayingInfoPropertyPlaybackRate: @(self.player.playing ? 1 : 0),
        MPNowPlayingInfoPropertyMediaType: @(MPNowPlayingInfoMediaTypeAudio),
    };
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = UIColor.systemBackgroundColor;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];

    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    NSURL *audio = [NSBundle.mainBundle URLForResource:@"probe" withExtension:@"wav"];
    if ([session setCategory:AVAudioSessionCategoryPlayback error:&error] &&
        [session setActive:YES error:&error] && audio) {
        self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:audio error:&error];
    }
    MPRemoteCommandCenter *commands = MPRemoteCommandCenter.sharedCommandCenter;
    __weak AudioProbe *weak = self;
    [commands.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak.player pause]; [weak publish]; });
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [commands.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak.player play]; [weak publish]; });
        return MPRemoteCommandHandlerStatusSuccess;
    }];

    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [controller.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:controller.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:controller.view.centerYAnchor],
    ]];
    if ([self.player play]) {
        [self publish];
        label.text = @"Local Audio Probe";
    } else {
        label.text = @"Local audio failed";
        NSLog(@"Probe playback failed: %@", error);
    }
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AudioProbe.class));
    }
}
