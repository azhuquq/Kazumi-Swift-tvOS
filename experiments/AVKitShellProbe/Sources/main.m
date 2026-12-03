#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import "KazumiAVKitShellProbe-Swift.h"

// B1: black Shadow timeline + MPV video, synchronized by the experimental bridge.
@interface ShellLauncher : UIViewController <AVPlayerViewControllerDelegate>
@property AVPlayer *shadow;
@property AVPlayerViewController *shell;
@property id tick;
@property UILabel *status;
@property UIButton *open;
@property ShellMPVAdapter *mpv;
@property AVKitMPVBridge *bridge;
@end

@implementation ShellLauncher
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    static BOOL checksOpened = NO;
    if (!checksOpened && [NSProcessInfo.processInfo.arguments containsObject:@"--b1-checks"]) {
        checksOpened = YES; [self openPlayer];
    }
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1];
    self.status = [UILabel new];
    self.status.text = @"B1 · Native AVKit ↔ MPV\nLocal MP4 · MPV authoritative timeline";
    self.status.numberOfLines = 0;
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.font = [UIFont systemFontOfSize:38 weight:UIFontWeightSemibold];
    self.open = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.open setTitle:@"Open native player" forState:UIControlStateNormal];
    [self.open addTarget:self action:@selector(openPlayer) forControlEvents:UIControlEventPrimaryActionTriggered];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.status, self.open]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 60;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[stack.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]]];
    NSLog(@"D0 B0 OS=%@", NSProcessInfo.processInfo.operatingSystemVersionString);
}
- (void)openPlayer {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"black" withExtension:@"mp4" subdirectory:@"Media"];
    NSURL *mediaURL = [NSBundle.mainBundle URLForResource:@"phase1-test" withExtension:@"mp4"];
    if (!url.isFileURL || !mediaURL.isFileURL) { self.status.text = @"FAILED: missing bundled MP4"; return; }
    self.open.enabled = NO;
    AVURLAsset *source = [AVURLAsset URLAssetWithURL:url options:nil];
    // Metadata-only read of the real fixture: never create an AVPlayerItem for it.
    AVURLAsset *media = [AVURLAsset URLAssetWithURL:mediaURL options:nil];
    [source loadValuesAsynchronouslyForKeys:@[@"tracks", @"duration"] completionHandler:^{
        [media loadValuesAsynchronouslyForKeys:@[@"duration"] completionHandler:^{
            dispatch_async(dispatch_get_main_queue(), ^{ [self prepare:source url:url mediaURL:mediaURL duration:media.duration]; });
        }];
    }];
}
- (void)prepare:(AVURLAsset *)source url:(NSURL *)url mediaURL:(NSURL *)mediaURL duration:(CMTime)target {
    NSError *error;
    AVAssetTrack *video = [source tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CMTime clip = source.duration;
    if (!video || !CMTIME_IS_NUMERIC(clip) || CMTimeGetSeconds(clip) <= 0 ||
        !CMTIME_IS_NUMERIC(target) || CMTimeGetSeconds(target) <= 0) {
        self.status.text = @"FAILED: fixture has no finite video track";
        NSLog(@"D0 source FAILED tracks=%@ duration=%f", source.tracks, CMTimeGetSeconds(clip));
        self.open.enabled = YES; return;
    }
    AVMutableComposition *composition = [AVMutableComposition composition];
    AVMutableCompositionTrack *track = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTime cursor = kCMTimeZero;
    NSUInteger count = 0;
    while (CMTimeCompare(cursor, target) < 0) {
        CMTime length = CMTimeMinimum(clip, CMTimeSubtract(target, cursor));
        if (![track insertTimeRange:CMTimeRangeMake(kCMTimeZero, length) ofTrack:video atTime:cursor error:&error]) {
            self.status.text = error.localizedDescription; self.open.enabled = YES;
            NSLog(@"D0 composition FAILED %@", error); return;
        }
        cursor = CMTimeAdd(cursor, length); count++;
    }
    NSLog(@"D0 SHADOW_RESOURCE=%@ fileOnly=%d sourceDuration=%.6f sourceAudioTracks=%lu segments=%lu compositionDuration=%.6f",
          url.absoluteString, url.isFileURL, CMTimeGetSeconds(clip), (unsigned long)[source tracksWithMediaType:AVMediaTypeAudio].count,
          (unsigned long)count, CMTimeGetSeconds(composition.duration));
    if (CMTimeCompare(composition.duration, target) != 0) {
        self.status.text = @"FAILED: shadow duration differs from local fixture"; self.open.enabled = YES; return;
    }
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:composition];
    AVMutableMetadataItem *title = [AVMutableMetadataItem metadataItem];
    title.identifier = AVMetadataCommonIdentifierTitle;
    title.value = @"B1 · MPV local test MP4 · Native controls";
    title.extendedLanguageTag = @"und";
    item.externalMetadata = @[title];
    self.shadow = [AVPlayer playerWithPlayerItem:item];
    self.shadow.muted = YES;
    self.shadow.allowsExternalPlayback = NO;
    self.shadow.audiovisualBackgroundPlaybackPolicy = AVPlayerAudiovisualBackgroundPlaybackPolicyPauses;
    self.shell = [AVPlayerViewController new];
    self.shell.player = self.shadow;
    self.shell.delegate = self;
    self.shell.showsPlaybackControls = YES;
    self.shell.playbackControlsIncludeTransportBar = YES;
    self.shell.transportBarIncludesTitleView = YES;
    self.shell.allowsPictureInPicturePlayback = NO;
    self.shell.speeds = @[[[AVPlaybackSpeed alloc] initWithRate:1 localizedName:@"1×"]];
    [self.shell selectSpeed:self.shell.speeds.firstObject];
    self.shell.modalPresentationStyle = UIModalPresentationFullScreen;
    // Only video and a non-interactive visual label go into the public overlay.
    self.mpv = [[ShellMPVAdapter alloc] initWithMediaURL:mediaURL];
    self.bridge = [[AVKitMPVBridge alloc] initWithShadow:self.shadow mpv:self.mpv];
    UIView *render = self.mpv.renderView;
    render.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new]; label.text = @"B1 · MPV VIDEO + AUDIO · NATIVE CONTROL BRIDGE";
    label.font = [UIFont monospacedSystemFontOfSize:18 weight:UIFontWeightRegular];
    label.textColor = [UIColor colorWithWhite:0.65 alpha:1]; label.userInteractionEnabled = NO;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *overlay = self.shell.contentOverlayView;
    overlay.userInteractionEnabled = NO;
    [overlay addSubview:render];
    [NSLayoutConstraint activateConstraints:@[[render.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor],
        [render.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor],
        [render.topAnchor constraintEqualToAnchor:overlay.topAnchor],
        [render.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor]]];
    [overlay addSubview:label];
    [NSLayoutConstraint activateConstraints:@[[label.topAnchor constraintEqualToAnchor:overlay.topAnchor constant:50],
        [label.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:70]]];
    for (NSString *key in @[@"rate", @"defaultRate", @"timeControlStatus"]) {
        [self.shadow addObserver:self forKeyPath:key options:NSKeyValueObservingOptionNew context:NULL];
    }
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];
    __weak ShellLauncher *weakSelf = self;
    self.tick = [self.shadow addPeriodicTimeObserverForInterval:CMTimeMake(5, 1) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
        ShellLauncher *s = weakSelf;
        NSLog(@"D0 clock=%.3f duration=%.3f rate=%.2f defaultRate=%.2f status=%ld selectedSpeed=%.2f",
              CMTimeGetSeconds(time), CMTimeGetSeconds(s.shadow.currentItem.duration), s.shadow.rate,
              s.shadow.defaultRate, (long)s.shadow.timeControlStatus, s.shell.selectedSpeed.rate);
    }];
    [self presentViewController:self.shell animated:YES completion:^{
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--b1-checks"]) [self.bridge runChecks];
    }];
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    NSLog(@"D0 observation %@=%@ time=%.3f error=%@", key, change[NSKeyValueChangeNewKey],
          CMTimeGetSeconds(self.shadow.currentTime), self.shadow.currentItem.error);
}
- (CMTime)playerViewController:(AVPlayerViewController *)vc timeToSeekAfterUserNavigatedFromTime:(CMTime)old toTime:(CMTime)target {
    NSLog(@"D0 NATIVE_SEEK from=%.3f to=%.3f", CMTimeGetSeconds(old), CMTimeGetSeconds(target));
    return CMTimeMakeWithSeconds([self.bridge nativeNavigationFrom:CMTimeGetSeconds(old) to:CMTimeGetSeconds(target)], 600);
}
- (void)playerViewController:(AVPlayerViewController *)vc willResumePlaybackAfterUserNavigatedFromTime:(CMTime)old toTime:(CMTime)target {
    NSLog(@"B1 NATIVE_WILL_RESUME from=%.3f target=%.3f shadowRate=%.2f", CMTimeGetSeconds(old), CMTimeGetSeconds(target), self.shadow.rate);
    [self.bridge nativeWillResumeFrom:CMTimeGetSeconds(old) to:CMTimeGetSeconds(target)];
}
- (void)playerViewController:(AVPlayerViewController *)vc willTransitionToVisibilityOfTransportBar:(BOOL)visible withAnimationCoordinator:(id<AVPlayerViewControllerAnimationCoordinator>)coordinator {
    NSLog(@"D0 nativeTransportBar visible=%d", visible);
}
- (void)playerViewControllerWillBeginDismissalTransition:(AVPlayerViewController *)vc {
    [self.bridge invalidate]; NSLog(@"B1 Back dismissal: bridge invalidated before Shadow pause");
}
- (void)playerViewControllerDidEndDismissalTransition:(AVPlayerViewController *)vc {
    [self stopShadow];
}
- (void)stopShadow {
    [self.bridge invalidate]; self.bridge = nil;
    [self.mpv stop]; self.mpv = nil;
    if (!self.shadow) return;
    [self.shadow pause];
    for (NSString *key in @[@"rate", @"defaultRate", @"timeControlStatus"]) [self.shadow removeObserver:self forKeyPath:key];
    [self.shadow.currentItem removeObserver:self forKeyPath:@"status"];
    if (self.tick) [self.shadow removeTimeObserver:self.tick];
    self.tick = nil; [self.shadow replaceCurrentItemWithPlayerItem:nil];
    self.shell.player = nil; self.shell = nil; self.shadow = nil; self.open.enabled = YES;
    NSLog(@"D0 shadow released; returned to launcher");
}
@end

@interface ShellSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation ShellSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [ShellFeatureLauncher new];
    [self.window makeKeyAndVisible];
}
- (void)sceneDidEnterBackground:(UIScene *)scene {
    ShellFeatureLauncher *launcher = (ShellFeatureLauncher *)self.window.rootViewController;
    [launcher dismissViewControllerAnimated:NO completion:nil];
    [launcher stopForBackground];
}
@end

@interface ShellAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation ShellAppDelegate
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(ShellAppDelegate.class)); }
}
