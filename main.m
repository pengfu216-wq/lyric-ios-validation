#import <UIKit/UIKit.h>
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
@interface Search : UITableViewController <UISearchBarDelegate, UIDocumentPickerDelegate>
@end
@implementation Search {
    UISearchBar *_bar;
    NSArray *_songs;
    NSString *_status;
    NSUInteger _generation;
    BOOL _saving;
    NSURL *_temp;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"歌词搜索";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    _bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0,0,320,56)];
    _bar.placeholder = @"输入歌名或歌手"; _bar.delegate = self;
    _bar.searchBarStyle = UISearchBarStyleMinimal;
    self.tableView.tableHeaderView = _bar;
    self.tableView.rowHeight = 72;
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
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"song"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"song"];
    NSDictionary *song = _songs[index.row];
    cell.textLabel.text = song[@"name"];
    cell.detailTextLabel.text = [[(song[@"ar"] ?: song[@"artists"]) valueForKey:@"name"] componentsJoinedByString:@" / "];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    UIButton *b = button(@"下载 LRC", self, @selector(download:));
    b.tag = index.row; b.frame = CGRectMake(0,0,80,44); b.accessibilityLabel = [@"下载歌词，" stringByAppendingString:cell.textLabel.text ?: @""];
    cell.accessoryView = b; cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}
- (void)message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"歌词下载" message:message preferredStyle:UIAlertControllerStyleAlert];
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
        NSString *name = [song[@"name"] stringByReplacingOccurrencesOfString:@"[/\\\\:\\p{Cntrl}]" withString:@"_" options:NSRegularExpressionSearch range:NSMakeRange(0,[song[@"name"] length])];
        if (name.length > 48) name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,48)]];
        NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSURL *file = [dir URLByAppendingPathComponent:[name stringByAppendingString:@".lrc"]];
        NSError *err = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:&err] ||
            ![lrc writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:&err]) { [self message:err.localizedDescription]; return; }
        self->_temp = dir;
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[file] asCopy:YES];
        picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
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
    fetch(@"/api/login/qrcode/unikey", @{@"type":@1,@"timestamp":@((long long)(NSDate.date.timeIntervalSince1970*1000))}, ^(NSDictionary *j,NSString *error){
        if (token != self->_generation) return;
        NSString *key = j[@"unikey"];
        if (![key isKindOfClass:NSString.class] || !key.length) { self->_status.text = error ?: @"获取失败，请刷新二维码"; return; }
        NSString *link = [@"https://music.163.com/login?codekey=" stringByAppendingString:key];
        CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [filter setValue:[link dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
        CIImage *frame = [filter.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(6,6)];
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
        fetch(@"/api/login/qrcode/client/login", @{@"key":key,@"type":@1,@"timestamp":@((long long)(NSDate.date.timeIntervalSince1970*1000))}, ^(NSDictionary *j,NSString *err){
            if (token != self->_generation) return;
            switch ([j[@"code"] integerValue]) {
                case 801: case 802:
                    if ([j[@"code"] integerValue] == 802) self->_status.text = @"已扫码，请在网易云音乐中确认";
                    [self poll:key token:token]; break;
                case 803:
                    self->_qr.image = nil;
                    self->_status.text = loggedIn() ? @"登录成功" : @"未获取到登录凭据，请刷新重试";
                    if (loggedIn()) [self search]; break;
                default: self->_qr.image = nil; self->_status.text = err ?: @"二维码已失效，请刷新"; break;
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
