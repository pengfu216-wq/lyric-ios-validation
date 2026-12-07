#import <MediaPlayer/AVPlayerItem+MediaPlayerAdditions.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreImage/CoreImage.h>

static NSString *const site = @"https://music.163.com";
typedef void (^Reply)(NSDictionary *, NSString *);
static void fetch(NSString *path, NSDictionary *params, Reply reply) {
    NSURLComponents *url = [NSURLComponents componentsWithString:[site stringByAppendingString:path]];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *key in params) [items addObject:[NSURLQueryItem queryItemWithName:key value:[params[key] description]]];
    url.queryItems = items;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:18];
    [req setValue:@"https://music.163.com/" forHTTPHeaderField:@"Referer"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *err) {
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        BOOL valid = [(NSHTTPURLResponse *)response statusCode] == 200 && [json isKindOfClass:NSDictionary.class];
        dispatch_async(dispatch_get_main_queue(), ^{reply(valid ? json : nil, err.localizedDescription ?: (valid ? nil : @"服务暂时不可用，请重试"));});
    }] resume];
}
static UIButton *button(NSString *title, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
static BOOL loggedIn(void) {
    for (NSHTTPCookie *c in [NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:[NSURL URLWithString:site]])
        if ([c.name isEqual:@"MUSIC_U"] && c.value.length) return YES;
    return NO;
}
static NSURL *mediaURL(id raw) {
    if (![raw isKindOfClass:NSString.class]) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:raw];
    if (!parts.host.length || ![@[@"http",@"https"] containsObject:parts.scheme.lowercaseString]) return nil;
    parts.scheme = @"https";
    return parts.URL;
}

static NSURL *exportPath(NSDictionary *song, NSString *extension, NSError **error) {
    NSString *raw = song[@"name"];
    NSString *name = [raw stringByReplacingOccurrencesOfString:@"[/\\\\:\\p{Cntrl}]" withString:@"_" options:NSRegularExpressionSearch range:NSMakeRange(0,raw.length)];
    if (name.length > 48) name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,48)]];
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    return [dir URLByAppendingPathComponent:[name stringByAppendingPathExtension:extension]];
}

static NSString *playClock(double seconds) {
    NSInteger n = isfinite(seconds) && seconds > 0 ? (NSInteger)seconds : 0;
    return [NSString stringWithFormat:@"%ld:%02ld",(long)(n / 60),(long)(n % 60)];
}

@interface Playback : NSObject <MPNowPlayingSessionDelegate>
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,copy) NSNumber *songID;
@property(nonatomic,copy) NSString *issue;
@property(nonatomic) BOOL wantsPlay;
@property(nonatomic) BOOL sessionActive;
@property(nonatomic,strong) NSDictionary *song;
@property(nonatomic,strong) MPMediaItemArtwork *artwork;
@property(nonatomic,strong) MPNowPlayingSession *mediaSession API_AVAILABLE(ios(16.0));
@property(nonatomic,strong) id clockObserver;
@property(nonatomic,strong) NSMutableArray *remoteTargets;
@property(nonatomic) NSUInteger request;
@property(nonatomic,copy) void (^changed)(void);
@end
@implementation Playback
- (MPNowPlayingInfoCenter *)infoCenter {
    if (@available(iOS 16.0, *)) {
        if (self.mediaSession) return self.mediaSession.nowPlayingInfoCenter;
    }
    return MPNowPlayingInfoCenter.defaultCenter;
}
- (void)publishNowPlaying {
    if (!self.song || !self.player) return;
    double duration = CMTimeGetSeconds(self.player.currentItem.duration);
    double elapsed = CMTimeGetSeconds(self.player.currentTime);
    NSMutableDictionary *info = [@{MPMediaItemPropertyTitle:self.song[@"name"] ?: @"",
        MPNowPlayingInfoPropertyMediaType:@(MPNowPlayingInfoMediaTypeAudio),
        MPMediaItemPropertyArtist:[[self.song[@"ar"] valueForKey:@"name"] componentsJoinedByString:@" / "] ?: @"",
        MPMediaItemPropertyPlaybackDuration:@(isfinite(duration) && duration>0 ? duration : [self.song[@"dt"] doubleValue]/1000),
        MPNowPlayingInfoPropertyElapsedPlaybackTime:@(isfinite(elapsed) ? elapsed : 0),
        MPNowPlayingInfoPropertyPlaybackRate:@(self.wantsPlay ? self.player.rate : 0)} mutableCopy];
    if (self.artwork) info[MPMediaItemPropertyArtwork] = self.artwork;
    if (@available(iOS 16.0, *)) {
        // AVPlayer publishes its own elapsed time, rate and duration.
        [info removeObjectsForKeys:@[MPMediaItemPropertyPlaybackDuration, MPNowPlayingInfoPropertyElapsedPlaybackTime, MPNowPlayingInfoPropertyPlaybackRate]];
        AVPlayerItem *item = self.player.currentItem;
        if (![item.nowPlayingInfo isEqual:info]) item.nowPlayingInfo = info;
        return;
    }
    self.infoCenter.nowPlayingInfo = info;
}
- (void)notify { [self publishNowPlaying]; if (self.changed) self.changed(); }
- (void)seekSeconds:(double)seconds {
    if (!self.player || !isfinite(seconds)) return;
    [self.player seekToTime:CMTimeMakeWithSeconds(MAX(0,seconds),600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished){
        if (finished) dispatch_async(dispatch_get_main_queue(), ^{[self publishNowPlaying];});
    }];
}
- (void)installRemoteCommands:(MPRemoteCommandCenter *)center {
    self.remoteTargets = [NSMutableArray array];
    __weak Playback *weak = self;
    for (MPRemoteCommand *command in @[center.playCommand,center.pauseCommand,center.togglePlayPauseCommand,center.changePlaybackPositionCommand]) {
        command.enabled = YES;
        id target = [command addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){
            Playback *owner = weak;
            if (!owner || !owner.player) return MPRemoteCommandHandlerStatusNoSuchContent;
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([event isKindOfClass:MPChangePlaybackPositionCommandEvent.class]) {
                    [owner seekSeconds:((MPChangePlaybackPositionCommandEvent *)event).positionTime];
                } else {
                    BOOL play = event.command == center.playCommand || (event.command == center.togglePlayPauseCommand && !owner.wantsPlay);
                    if (play != owner.wantsPlay) [owner toggle:owner.song];
                }
            });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
        [self.remoteTargets addObject:@[command,target]];
    }
}
- (void)dealloc {
    for (NSArray *entry in _remoteTargets) [(MPRemoteCommand *)entry[0] removeTarget:entry[1]];
    if (_clockObserver) [_player removeTimeObserver:_clockObserver];
}
- (void)deactivateAudio {
    if (self.sessionActive) {
        [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        self.sessionActive = NO;
    }
}
- (void)nowPlayingSessionDidChangeCanBecomeActive:(MPNowPlayingSession *)session API_AVAILABLE(ios(16.0)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (session == self.mediaSession && self.wantsPlay && session.canBecomeActive && !session.isActive)
            [session becomeActiveIfPossibleWithCompletion:nil];
    });
}
- (void)play {
    if (!self.player) return;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback error:&error] || ![session setActive:YES error:&error]) {
        self.issue = error.localizedDescription; self.wantsPlay = NO; return;
    }
    self.sessionActive = YES;
    [self.player play];
    if (@available(iOS 16.0, *)) {
        [self.mediaSession becomeActiveIfPossibleWithCompletion:nil];
    }
}
- (void)halt {
    self.request++; [self.player pause];
    if (self.clockObserver) { [self.player removeTimeObserver:self.clockObserver]; self.clockObserver = nil; }
    if (@available(iOS 16.0, *)) self.player.currentItem.nowPlayingInfo = nil;
    else self.infoCenter.nowPlayingInfo = nil;
    for (NSArray *entry in self.remoteTargets) [(MPRemoteCommand *)entry[0] removeTarget:entry[1]];
    self.remoteTargets = nil;
    if (@available(iOS 16.0, *)) self.mediaSession = nil;
    self.player = nil; self.song = nil; self.artwork = nil; [self deactivateAudio];
    self.songID = nil; self.issue = nil; self.wantsPlay = NO; [self notify];
}
- (instancetype)init {
    if ((self = [super init])) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(ended:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
    }
    return self;
}
- (void)interrupted:(NSNotification *)note {
    if ([note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeBegan) return;
    self.sessionActive = NO;
    self.wantsPlay = NO; [self.player pause]; [self notify];
}
- (void)ended:(NSNotification *)n {
    if (self.player && n.object == self.player.currentItem) {
        self.wantsPlay = NO; [self.player seekToTime:kCMTimeZero]; [self deactivateAudio]; [self notify];
    }
}
- (void)toggle:(NSDictionary *)song {
    NSNumber *key = song[@"id"];
    if ([self.songID isEqual:key] && !self.issue && self.player.status != AVPlayerStatusFailed && self.player.currentItem.status != AVPlayerItemStatusFailed) {
        self.wantsPlay = !self.wantsPlay;
        if (self.wantsPlay) [self play]; else { [self.player pause]; }
        [self notify]; return;
    }
    [self halt]; self.song = song; self.songID = key; self.wantsPlay = YES; NSUInteger token = self.request;
    [self notify];
    fetch(@"/api/song/enhance/player/url",@{@"ids":[NSString stringWithFormat:@"[%@]",key],@"br":@128000},^(NSDictionary *json,NSString *error){
        if (token != self.request) return;
        NSArray *items = json[@"data"];
        NSDictionary *item = [items isKindOfClass:NSArray.class] ? items.firstObject : nil;
        NSURL *url = [item isKindOfClass:NSDictionary.class] && [key isEqual:item[@"id"]] ? mediaURL(item[@"url"]) : nil;
        if (!url) { self.wantsPlay = NO; self.issue = error ?: @"当前帐号暂无这首歌的试听音源"; }
        else {
            self.player = [AVPlayer playerWithURL:url];
            if (@available(iOS 16.0, *)) {
                self.mediaSession = [[MPNowPlayingSession alloc] initWithPlayers:@[self.player]];
                self.mediaSession.automaticallyPublishesNowPlayingInfo = YES;
                self.mediaSession.delegate = self;
                [self publishNowPlaying];
                [self installRemoteCommands:self.mediaSession.remoteCommandCenter];
            } else {
                [self installRemoteCommands:MPRemoteCommandCenter.sharedCommandCenter];
            }
            __weak Playback *weak = self;
            self.clockObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMake(3,1) queue:dispatch_get_main_queue() usingBlock:^(CMTime time){[weak publishNowPlaying];}];
            NSURLComponents *cover = [NSURLComponents componentsWithString:[mediaURL(song[@"al"][@"picUrl"]) absoluteString] ?: @""];
            if (cover.host.length) {
                cover.query = @"param=300y300";
                [[NSURLSession.sharedSession dataTaskWithURL:cover.URL completionHandler:^(NSData *data, NSURLResponse *response, NSError *err){
                    UIImage *img = data ? [UIImage imageWithData:data] : nil;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (img && token == self.request) {
                            self.artwork = [[MPMediaItemArtwork alloc] initWithBoundsSize:img.size requestHandler:^UIImage *(CGSize size){return img;}];
                            [self publishNowPlaying];
                        }
                    });
                }] resume];
            }
            if (self.wantsPlay) [self play];
        }
        [self notify];
    });
}
@end

@interface SongDetail : UIViewController
@property(nonatomic,strong) NSDictionary *song;
@property(nonatomic,strong) Playback *playback;
@property(nonatomic,strong) UIImage *artwork;
@end
@implementation SongDetail {
    UILabel *_clock;
    UIButton *_control;
    UISlider *_slider;
    UITextView *_words;
    NSTimer *_timer;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"歌曲详情";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIImageView *art = [[UIImageView alloc] initWithImage:self.artwork ?: [UIImage systemImageNamed:@"music.note"]];
    art.contentMode = UIViewContentModeScaleAspectFill; art.clipsToBounds = YES; art.layer.cornerRadius = 12;
    [art.widthAnchor constraintEqualToConstant:84].active = YES; [art.heightAnchor constraintEqualToConstant:84].active = YES;
    UILabel *title = [UILabel new]; title.text = self.song[@"name"]; title.numberOfLines = 2; title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    UILabel *artist = [UILabel new]; artist.text = [[self.song[@"ar"] valueForKey:@"name"] componentsJoinedByString:@" / "]; artist.textColor = UIColor.secondaryLabelColor;
    UIStackView *meta = [[UIStackView alloc] initWithArrangedSubviews:@[title,artist]]; meta.axis = UILayoutConstraintAxisVertical; meta.spacing = 6;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[art,meta]]; head.spacing = 16; head.alignment = UIStackViewAlignmentCenter;
    UILabel *heading = [UILabel new]; heading.text = @"歌词"; heading.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _words = [UITextView new]; _words.editable = NO; _words.text = @"正在获取歌词…"; _words.accessibilityIdentifier = @"songLyrics";
    _words.font = [UIFont systemFontOfSize:18]; _words.backgroundColor = UIColor.secondarySystemBackgroundColor; _words.layer.cornerRadius = 14; _words.textContainerInset = UIEdgeInsetsMake(14,12,14,12);
    _clock = [UILabel new]; _clock.accessibilityIdentifier = @"elapsed"; _clock.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
    _slider = [UISlider new]; _slider.continuous = NO; _slider.accessibilityLabel = @"歌曲进度"; [_slider addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged];
    _control = button(@"开始播放",self,@selector(toggle)); _control.accessibilityIdentifier = @"transport";
    _control.backgroundColor = UIColor.systemRedColor; [_control setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; _control.layer.cornerRadius = 12;
    [_control.heightAnchor constraintEqualToConstant:48].active = YES;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[head,heading,_words,_clock,_slider,_control]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 12; stack.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:stack];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],[stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],[stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:10],[stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12]]];
    fetch(@"/api/song/lyric",@{@"id":self.song[@"id"],@"lv":@(-1)},^(NSDictionary *j,NSString *err){
        NSString *lrc = [j[@"lrc"] isKindOfClass:NSDictionary.class] ? j[@"lrc"][@"lyric"] : nil;
        if (![lrc isKindOfClass:NSString.class]) lrc = @"";
        NSString *clean = [lrc stringByReplacingOccurrencesOfString:@"\\[[0-9]+:[0-9.:]+\\]\\s*" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0,lrc.length)];
        self->_words.text = clean.length ? clean : (err ?: @"暂无歌词");
    });
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [self update];
    __weak SongDetail *weak = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t){[weak update];}];
}
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [_timer invalidate]; }
- (void)update {
    BOOL same = [self.playback.songID isEqual:self.song[@"id"]];
    AVPlayer *p = same ? self.playback.player : nil;
    double duration = p ? CMTimeGetSeconds(p.currentItem.duration) : 0;
    BOOL ready = isfinite(duration) && duration>0;
    double now = p ? CMTimeGetSeconds(p.currentTime) : 0;
    _slider.enabled = ready; _slider.maximumValue = ready ? duration : 1;
    if (!_slider.tracking) _slider.value = isfinite(now) ? now : 0;
    NSString *issue = same ? self.playback.issue : nil;
    if (p.currentItem.status == AVPlayerItemStatusFailed) issue = @"音频播放失败，请重试";
    _clock.text = issue ?: [NSString stringWithFormat:@"%@ / %@",playClock(now),playClock(ready ? duration : [self.song[@"dt"] doubleValue]/1000)];
    [_control setTitle:same && self.playback.wantsPlay && !issue ? @"暂停" : @"开始播放" forState:UIControlStateNormal];
}
- (void)seek { if (_slider.enabled) [self.playback seekSeconds:_slider.value]; }
- (void)toggle {[self.playback toggle:self.song]; [self update];}
@end

@interface SongCell : UITableViewCell
@property(nonatomic,strong) UIImageView *cover;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *artist;
@property(nonatomic,strong) UIButton *preview;
@property(nonatomic,strong) UIButton *lyrics;
@property(nonatomic,strong) UIButton *audio;
@property(nonatomic,strong) NSURL *representedURL;
@property(nonatomic,strong) NSURLSessionDataTask *imageTask;
@end
@implementation SongCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuse {
    if (!(self = [super initWithStyle:style reuseIdentifier:reuse])) return nil;
    _cover = [UIImageView new]; _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES; _cover.layer.cornerRadius = 8;
    _cover.backgroundColor = UIColor.secondarySystemFillColor;
    _cover.isAccessibilityElement = YES; _cover.accessibilityTraits = UIAccessibilityTraitImage;
    _titleLabel = [UILabel new]; _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _artist = [UILabel new]; _artist.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _artist.textColor = UIColor.secondaryLabelColor;
    _lyrics = [UIButton buttonWithType:UIButtonTypeSystem]; [_lyrics setTitle:@"下载 LRC" forState:UIControlStateNormal];
    _audio = [UIButton buttonWithType:UIButtonTypeSystem]; [_audio setTitle:@"下载音频" forState:UIControlStateNormal];
    _audio.accessibilityIdentifier = @"audioDownload"; _lyrics.accessibilityIdentifier = @"lyricsDownload";
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[_lyrics,_audio]];
    actions.spacing = 20;
    UIStackView *info = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel,_artist,actions]];
    info.axis = UILayoutConstraintAxisVertical; info.alignment = UIStackViewAlignmentLeading;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_cover,info]];
    row.spacing = 12; row.alignment = UIStackViewAlignmentCenter; row.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:row];
    UILayoutGuide *g = self.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[[row.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],[row.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],[row.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],[_cover.widthAnchor constraintEqualToConstant:60],[_cover.heightAnchor constraintEqualToConstant:60],[actions.heightAnchor constraintEqualToConstant:44]]];
    _preview = [UIButton buttonWithType:UIButtonTypeSystem]; _preview.translatesAutoresizingMaskIntoConstraints = NO;
    _preview.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.60]; _preview.layer.cornerRadius = 16; _preview.tintColor = UIColor.whiteColor;
    _preview.accessibilityIdentifier = @"coverPlay";
    [self.contentView addSubview:_preview];
    [NSLayoutConstraint activateConstraints:@[[_preview.centerXAnchor constraintEqualToAnchor:_cover.centerXAnchor],[_preview.centerYAnchor constraintEqualToAnchor:_cover.centerYAnchor],[_preview.widthAnchor constraintEqualToConstant:32],[_preview.heightAnchor constraintEqualToConstant:32]]];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    return self;
}
- (void)showCover:(UIImage *)image {
    self.cover.image = image ?: [UIImage systemImageNamed:@"music.note"];
    self.cover.accessibilityIdentifier = image ? @"loadedCover" : @"placeholderCover";
    self.cover.accessibilityLabel = [NSString stringWithFormat:@"%@，%@",self.titleLabel.text,image ? @"专辑封面" : @"暂无封面"];
}
- (void)loadCover:(NSURL *)url cache:(NSCache *)cache {
    [self.imageTask cancel]; self.representedURL = url;
    UIImage *cached = url ? [cache objectForKey:url] : nil;
    [self showCover:cached];
    if (!url || cached) return;
    __weak SongCell *weakCell = self;
    self.imageTask = [NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = !error && data.length ? [UIImage imageWithData:data] : nil;
        if (!image) return;
        [cache setObject:image forKey:url];
        dispatch_async(dispatch_get_main_queue(), ^{
            SongCell *cell = weakCell;
            if ([cell.representedURL isEqual:url]) [cell showCover:image];
        });
    }];
    [self.imageTask resume];
}
@end

@interface Search : UITableViewController <UISearchBarDelegate, UIDocumentPickerDelegate>
@end
@implementation Search {
    UISearchBar *_bar;
    NSArray *_songs;
    NSString *_status;
    NSUInteger _generation;
    BOOL _saving;
    NSURL *_temp;
    NSCache *_covers;
    Playback *_playback;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"歌曲搜索";
    _playback = [Playback new]; __weak Search *weak = self;
    _playback.changed = ^{[weak refreshPreviews];};
    _covers = [NSCache new]; _covers.countLimit = 100;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    _bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0,0,320,56)];
    _bar.placeholder = @"输入歌名或歌手"; _bar.delegate = self;
    _bar.searchBarStyle = UISearchBarStyleMinimal;
    self.tableView.tableHeaderView = _bar;
    self.tableView.rowHeight = 102;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [bar resignFirstResponder];
    NSString *query = [bar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSUInteger token = ++_generation;
    _songs = @[]; _status = query.length ? @"正在搜索…" : @"请输入歌名或歌手";
    [self.tableView reloadData];
    if (!query.length) return;
    fetch(@"/api/cloudsearch/pc", @{@"s":query,@"type":@1,@"limit":@50,@"offset":@0}, ^(NSDictionary *j, NSString *error){
        if (token != self->_generation) return;
        NSDictionary *result = [j[@"result"] isKindOfClass:NSDictionary.class] ? j[@"result"] : nil;
        NSArray *songs = result[@"songs"];
        self->_songs = [songs isKindOfClass:NSArray.class] ? songs : @[];
        self->_status = error ?: ([j[@"code"] integerValue] != 200 ? @"搜索失败，请重试" : self->_songs.count ? @"搜索结果" : @"没有找到歌曲，试试其他关键词");
        [self.tableView reloadData];
    });
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {return _status;}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {return _songs.count;}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)index {
    SongCell *cell = [tv dequeueReusableCellWithIdentifier:@"song"];
    if (!cell) {
        cell = [[SongCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"song"];
        [cell.preview addTarget:self action:@selector(preview:) forControlEvents:UIControlEventTouchUpInside];
        [cell.lyrics addTarget:self action:@selector(download:) forControlEvents:UIControlEventTouchUpInside];
        [cell.audio addTarget:self action:@selector(downloadAudio:) forControlEvents:UIControlEventTouchUpInside];
    }
    NSDictionary *song = _songs[index.row];
    cell.titleLabel.text = song[@"name"];
    cell.artist.text = [[(song[@"ar"] ?: song[@"artists"]) valueForKey:@"name"] componentsJoinedByString:@" / "];
    cell.preview.tag = cell.lyrics.tag = cell.audio.tag = index.row;
    [self stylePreview:cell song:song];
    NSURL *art = mediaURL(song[@"al"][@"picUrl"]);
    NSURLComponents *thumb = art ? [NSURLComponents componentsWithURL:art resolvingAgainstBaseURL:NO] : nil;
    if (thumb && !thumb.query.length) thumb.query = @"param=180y180";
    [cell loadCover:thumb.URL cache:_covers];
    return cell;
}
- (void)stylePreview:(SongCell *)cell song:(NSDictionary *)song {
    BOOL playing = _playback.wantsPlay && [_playback.songID isEqual:song[@"id"]];
    [cell.preview setImage:[UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    cell.preview.accessibilityLabel = playing ? @"暂停试听" : @"播放试听";
}
- (void)refreshPreviews {
    for (NSIndexPath *index in self.tableView.indexPathsForVisibleRows)
        if (index.row < _songs.count) [self stylePreview:(SongCell *)[self.tableView cellForRowAtIndexPath:index] song:_songs[index.row]];
    if (_playback.issue && self.view.window) self.navigationItem.prompt = _playback.issue;
}
- (void)preview:(UIButton *)sender {
    self.navigationItem.prompt = nil;
    if (sender.tag < _songs.count) [_playback toggle:_songs[sender.tag]];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    SongDetail *detail = [SongDetail new]; detail.song = _songs[index.row]; detail.playback = _playback;
    detail.artwork = ((SongCell *)[table cellForRowAtIndexPath:index]).cover.image;
    [self.navigationController pushViewController:detail animated:YES];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated]; if (self.isMovingFromParentViewController) [_playback halt];
}
- (void)message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"下载提示" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)download:(UIButton *)sender {
    if (_saving || sender.tag >= _songs.count) return;
    _saving = YES;
    NSDictionary *song = _songs[sender.tag];
    self.navigationItem.prompt = @"正在获取歌词…";
    fetch(@"/api/song/lyric", @{@"id":song[@"id"],@"lv":@(-1),@"kv":@(-1),@"tv":@(-1)}, ^(NSDictionary *json, NSString *error){
        self->_saving = NO; self.navigationItem.prompt = nil;
        if (!self.view.window) return;
        if (error || [json[@"code"] integerValue] != 200) { [self message:error ?: @"获取歌词失败，请重试"]; return; }
        NSString *lrc = [json[@"lrc"] isKindOfClass:NSDictionary.class] ? json[@"lrc"][@"lyric"] : nil;
        if (![lrc isKindOfClass:NSString.class] || [lrc rangeOfString:@"\\[[0-9]+:[0-9]{2}" options:NSRegularExpressionSearch].location == NSNotFound) {
            [self message:@"这首歌暂无带时间轴的歌词"]; return;
        }
        NSError *err = nil;
        NSURL *file = exportPath(song, @"lrc", &err);
        if (!file || ![lrc writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:&err]) {
            if (file) [NSFileManager.defaultManager removeItemAtURL:file.URLByDeletingLastPathComponent error:nil];
            [self message:err.localizedDescription]; return;
        }
        [self exportFile:file];
    });
}
- (void)exportFile:(NSURL *)file {
    _temp = file.URLByDeletingLastPathComponent;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[file] asCopy:YES];
    picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
}
- (void)saveAudio:(NSDictionary *)info song:(NSDictionary *)song {
    NSURL *url = mediaURL(info[@"url"]);
    NSString *ext = [info[@"type"] isKindOfClass:NSString.class] ? [info[@"type"] lowercaseString] : nil;
    if (!url || [info[@"code"] integerValue] != 200 || ![info[@"id"] isEqual:song[@"id"]] ||
        (info[@"freeTrialInfo"] && info[@"freeTrialInfo"] != NSNull.null) ||
        ![@[@"mp3",@"m4a",@"aac",@"flac",@"wav"] containsObject:ext ?: @""]) {
        [self finishAudio:nil error:@"当前帐号暂无这首歌曲的完整音频下载权限"]; return;
    }
    self.navigationItem.prompt = @"正在下载音频…";
    [[NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL *tmp, NSURLResponse *response, NSError *error) {
        NSString *message = error.localizedDescription;
        NSURL *file = nil;
        if (!message && [(NSHTTPURLResponse *)response statusCode] == 200 && tmp) {
            NSError *fileError = nil;
            AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:tmp error:&fileError];
            NSNumber *bytes = nil;
            [tmp getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
            long long expected = [info[@"size"] longLongValue];
            if (player.duration > 0 && bytes.longLongValue > 0 && (expected <= 0 || bytes.longLongValue == expected)) {
                file = exportPath(song, ext, &fileError);
                if (file && ![NSFileManager.defaultManager moveItemAtURL:tmp toURL:file error:&fileError]) {
                    [NSFileManager.defaultManager removeItemAtURL:file.URLByDeletingLastPathComponent error:nil]; file = nil;
                }
            }
            message = fileError.localizedDescription;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self finishAudio:file error:message ?: @"音频下载不完整，请重试"]; });
    }] resume];
}
- (void)finishAudio:(NSURL *)file error:(NSString *)error {
    _saving = NO; self.navigationItem.prompt = nil;
    if (!self.view.window) {
        if (file) [NSFileManager.defaultManager removeItemAtURL:file.URLByDeletingLastPathComponent error:nil];
        return;
    }
    if (file) [self exportFile:file]; else [self message:error];
}
- (void)downloadAudio:(UIButton *)sender {
    if (_saving || sender.tag >= _songs.count) return;
    NSDictionary *song = _songs[sender.tag];
    _saving = YES; self.navigationItem.prompt = @"正在获取下载地址…";
    // Public tracks with a free download entitlement also expose a standard-quality file.
    NSDictionary *priv = song[@"privilege"];
    BOOL freeDownload = [priv[@"fee"] isEqual:@0] && [priv[@"dl"] integerValue] >= 128000 && [priv[@"st"] integerValue] >= 0;
    NSString *path = freeDownload ? @"/api/song/enhance/player/url" : @"/api/song/enhance/download/url";
    NSDictionary *args = freeDownload ? @{@"ids":[NSString stringWithFormat:@"[%@]",song[@"id"]],@"br":@128000} : @{@"id":song[@"id"],@"br":@128000};
    fetch(path,args,^(NSDictionary *json, NSString *error){
        if (error) { [self finishAudio:nil error:error]; return; }
        if ([json[@"code"] integerValue] == 301) { [self finishAudio:nil error:@"请使用有下载权限的网易云帐号扫码登录后重试"]; return; }
        id data = json[@"data"];
        if ([data isKindOfClass:NSArray.class]) data = [data firstObject];
        [self saveAudio:[data isKindOfClass:NSDictionary.class] ? data : nil song:song];
    });
}
- (void)cleanup {if (_temp) [NSFileManager.defaultManager removeItemAtURL:_temp error:nil]; _temp = nil;}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)p {[self cleanup];}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray *)urls {[self cleanup];}
@end

@interface Login : UIViewController
@end
@implementation Login {
    UIImageView *_qr;
    UILabel *_status;
    UIButton *_refresh;
    NSUInteger _generation;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"网易云歌词";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *heading = [UILabel new]; heading.text = @"扫码登录"; heading.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    _qr = [UIImageView new]; _qr.backgroundColor = UIColor.whiteColor; _qr.contentMode = UIViewContentModeScaleAspectFit; _qr.layer.magnificationFilter = kCAFilterNearest;
    [_qr.widthAnchor constraintEqualToConstant:180].active = YES; [_qr.heightAnchor constraintEqualToConstant:180].active = YES;
    _status = [UILabel new]; _status.numberOfLines = 0; _status.textAlignment = NSTextAlignmentCenter; _status.textColor = UIColor.secondaryLabelColor;
    _refresh = button(@"刷新二维码",self,@selector(refresh));
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[heading,_qr,_status,_refresh,button(@"进入歌曲搜索",self,@selector(search))]];
    stack.axis = UILayoutConstraintAxisVertical; stack.alignment = UIStackViewAlignmentCenter; stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[stack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],[stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16]]];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated]; [self refresh];}
- (void)viewWillDisappear:(BOOL)animated {[super viewWillDisappear:animated]; ++_generation;}
- (void)search {[self.navigationController pushViewController:[[Search alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];}
- (void)refresh {
    NSUInteger token = ++_generation; _qr.image = nil;
    _qr.hidden = _refresh.hidden = loggedIn();
    if (_qr.hidden) {_status.text = @"已登录网易云音乐"; return;}
    _status.text = @"正在获取二维码…";
    fetch(@"/api/login/qrcode/unikey", @{@"type":@3,@"timestamp":@((long long)(NSDate.date.timeIntervalSince1970*1000))}, ^(NSDictionary *j,NSString *error){
        if (token != self->_generation) return;
        NSString *key = j[@"unikey"];
        if (![key isKindOfClass:NSString.class] || !key.length) { self->_status.text = error ?: @"获取失败，请刷新二维码"; return; }
        NSString *link = [@"https://music.163.com/login?codekey=" stringByAppendingString:key];
        CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [filter setValue:[link dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
        CIImage *code = filter.outputImage;
        CIImage *margin = [[CIImage imageWithColor:[CIColor colorWithRed:1 green:1 blue:1]] imageByCroppingToRect:CGRectInset(code.extent,-4,-4)];
        CIImage *frame = [[code imageByCompositingOverImage:margin] imageByApplyingTransform:CGAffineTransformMakeScale(6,6)];
        CGImageRef img = [[CIContext contextWithOptions:nil] createCGImage:frame fromRect:frame.extent];
        if (!img) {self->_status.text = @"二维码生成失败，请刷新"; return;}
        self->_qr.image = [UIImage imageWithCGImage:img]; CGImageRelease(img);
        self->_status.text = @"请使用网易云音乐 App 扫码";
        [self poll:key token:token];
    });
}
- (void)poll:(NSString *)key token:(NSUInteger)token {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (token != self->_generation) return;
        fetch(@"/api/login/qrcode/client/login", @{@"key":key,@"type":@3,@"timestamp":@((long long)(NSDate.date.timeIntervalSince1970*1000))}, ^(NSDictionary *j,NSString *err){
            if (token != self->_generation) return;
            switch ([j[@"code"] integerValue]) {
                case 801: case 802:
                    self->_status.text = [j[@"code"] integerValue] == 802 ? @"已扫码，请在网易云音乐中确认" : @"请使用网易云音乐 App 扫码";
                    [self poll:key token:token]; break;
                case 803:
                    self->_qr.image = nil;
                    self->_status.text = loggedIn() ? @"登录成功" : @"未获取到登录凭据，请刷新重试";
                    if (loggedIn()) [self search]; break;
                case 800: {
                    self->_qr.image = nil; self->_status.text = @"二维码已过期，正在刷新…";
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),dispatch_get_main_queue(), ^{if(token==self->_generation)[self refresh];}); break;
                }
                default:
                    self->_status.text = @"正在重试扫码状态查询…"; [self poll:key token:token]; break;
            }
        });
    });
}
@end
@interface App : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation App
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[Login new]];
    nav.navigationBar.prefersLargeTitles = YES;
    self.window.tintColor = UIColor.systemRedColor; self.window.rootViewController = nav; [self.window makeKeyAndVisible]; return YES;
}
@end
int main(int argc,char **argv) {@autoreleasepool {return UIApplicationMain(argc,argv,nil,NSStringFromClass(App.class));}}
