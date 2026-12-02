// Independently authored research harness. No WebKit headers, linker dependency,
// private entitlements, system method patches, or third-party source code.
#import "RuntimeProbeViewController.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <TargetConditionals.h>

typedef id (*InitViewCall)(id, SEL, CGRect, id);
typedef void (*SetObjectCall)(id, SEL, id);
typedef id (*LoadRequestCall)(id, SEL, NSURLRequest *);
typedef void (*EvaluateCall)(id, SEL, NSString *, void (^)(id, NSError *));

// Refuse a selector whose installed ABI differs from the expected API shape.
static BOOL Matches(id object, NSString *name, const char *result, NSArray<NSString *> *arguments) {
    NSMethodSignature *signature = [object methodSignatureForSelector:NSSelectorFromString(name)];
    if (!signature || strcmp(signature.methodReturnType, result) || signature.numberOfArguments != arguments.count + 2) return NO;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        if (strcmp([signature getArgumentTypeAtIndex:i + 2], arguments[i].UTF8String)) return NO;
    }
    return YES;
}

@interface RuntimeProbeViewController ()
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *states;
@property(nonatomic, strong) NSMutableArray<NSString *> *logs;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIView *webHost;
@property(nonatomic, strong) id runtimeView;
@property(nonatomic) BOOL started;
@property(nonatomic) BOOL finished;
@property(nonatomic) NSUInteger generation;
@end

@implementation RuntimeProbeViewController

- (NSArray<NSString *> *)names {
    return @[@"Framework", @"Runtime Classes", @"WebView", @"HTTPS Navigation", @"JavaScript / DOM", @"UserScript", @"ScriptMessageHandler"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.states = [NSMutableDictionary dictionary];
    self.logs = [NSMutableArray array];
    for (NSString *name in self.names) self.states[name] = @"Not Started";
    self.statusLabel = [UILabel new];
    self.statusLabel.textColor = UIColor.whiteColor;
    self.statusLabel.font = [UIFont monospacedSystemFontOfSize:22 weight:UIFontWeightRegular];
    self.statusLabel.numberOfLines = 0;
    self.webHost = [UIView new];
    self.webHost.backgroundColor = UIColor.darkGrayColor;
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.webHost];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.webHost.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:60],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:50],
        [self.statusLabel.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.48],
        [self.statusLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.bottomAnchor constant:-50],
        [self.webHost.leadingAnchor constraintEqualToAnchor:self.statusLabel.trailingAnchor constant:30],
        [self.webHost.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-60],
        [self.webHost.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:50],
        [self.webHost.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-50]
    ]];
    [self updateDisplay];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.started) return;
    self.started = YES;
    [self run];
}

- (void)updateDisplay {
    NSMutableString *text = [NSMutableString stringWithString:@"WebKit Runtime Research PoC\nNot for App Store distribution\n\n"];
    for (NSString *name in self.names) [text appendFormat:@"%@: %@\n", name, self.states[name]];
    [text appendString:@"\nProbe Logs\n"];
    for (NSString *line in [self.logs subarrayWithRange:NSMakeRange(self.logs.count > 11 ? self.logs.count - 11 : 0, MIN(self.logs.count, 11))]) [text appendFormat:@"%@\n", line];
    self.statusLabel.text = text;
}

- (void)record:(NSString *)message {
    NSAssert(NSThread.isMainThread, @"Runtime bridge must run on main thread");
    [self.logs addObject:message];
    fprintf(stdout, "WEBKIT_PROBE_LOG %s\n", message.UTF8String);
    fflush(stdout);
    [self updateDisplay];
}

- (void)state:(NSString *)name value:(NSString *)value {
    self.states[name] = value;
    [self record:[NSString stringWithFormat:@"%@: %@", name, value]];
}

- (void)finish {
    if (self.finished) return;
    self.finished = YES;
    self.generation++;
    NSDictionary *result = @{@"states": self.states, @"logs": self.logs, @"systemVersion": UIDevice.currentDevice.systemVersion,
                             @"physicalDevice": @(!TARGET_OS_SIMULATOR), @"scope": @"probes 1-5; no Cookie/storage/network hooks"};
    NSData *data = [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:nil];
    NSURL *url = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"webkit-probe-result.json"];
    [data writeToURL:url atomically:YES];
    fprintf(stdout, "WEBKIT_PROBE_RESULT %s\n", [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}

- (void)blockAfter:(NSString *)name reason:(NSString *)reason {
    [self record:reason];
    NSUInteger index = [self.names indexOfObject:name];
    for (NSUInteger i = index + 1; i < self.names.count; i++) [self state:self.names[i] value:@"Blocked"];
    [self finish];
}

- (void)run {
    [self state:@"Framework" value:@"Running"];
    BOOL loaded = NO;
    // Each path is a probe, not a filesystem or SDK modification.
    for (NSString *path in @[@"/System/Library/Frameworks/WebKit.framework/WebKit", @"/System/Library/PrivateFrameworks/WebKit.framework/WebKit", @"/System/Library/StagedFrameworks/Safari/WebKit.framework/WebKit"]) {
        dlerror();
        void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
        const char *error = dlerror();
        [self record:[NSString stringWithFormat:@"dlopen %@: %@; dlerror=%s", path, handle ? @"loaded" : @"failed", error ?: "none"]];
        // Keep the framework loaded while ObjC objects and callbacks may exist.
        if (handle) { loaded = YES; break; }
    }
    [self state:@"Framework" value:loaded ? @"Passed" : @"Failed"];
    if (!loaded) { [self blockAfter:@"Framework" reason:@"Stopped: no framework loaded; no workaround attempted."]; return; }
    [self state:@"Runtime Classes" value:@"Running"];
    BOOL classes = YES;
    for (NSString *name in @[@"WKWebView", @"WKWebViewConfiguration", @"WKUserContentController"]) {
        Class cls = NSClassFromString(name);
        [self record:[NSString stringWithFormat:@"Class %@: %@", name, cls ? @"found" : @"missing"]];
        classes &= cls != Nil;
    }
    [self state:@"Runtime Classes" value:classes ? @"Passed" : @"Failed"];
    if (!classes) { [self blockAfter:@"Runtime Classes" reason:@"Stopped: required class missing."]; return; }
    [self state:@"WebView" value:@"Running"];
    @try {
        id configuration = [NSClassFromString(@"WKWebViewConfiguration") new];
        id allocated = [NSClassFromString(@"WKWebView") alloc];
        if (!configuration || !Matches(allocated, @"initWithFrame:configuration:", @encode(id), @[@(@encode(CGRect)), @"@"])) {
            [self state:@"WebView" value:@"Failed"];
            [self blockAfter:@"WebView" reason:@"Configuration or initializer ABI unavailable."]; return;
        }
        self.runtimeView = ((InitViewCall)objc_msgSend)(allocated, NSSelectorFromString(@"initWithFrame:configuration:"), self.webHost.bounds, configuration);
        if (![self.runtimeView isKindOfClass:UIView.class]) {
            [self state:@"WebView" value:@"Failed"]; [self blockAfter:@"WebView" reason:@"Initializer returned no UIView."]; return;
        }
        UIView *view = self.runtimeView;
        view.frame = self.webHost.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.webHost addSubview:view];
        [self state:@"WebView" value:@"Passed"];
        [self navigate];
    } @catch (NSException *exception) {
        [self state:@"WebView" value:@"Failed"];
        [self blockAfter:@"WebView" reason:[NSString stringWithFormat:@"Exception %@: %@", exception.name, exception.reason]];
    }
}

- (void)navigate {
    [self state:@"HTTPS Navigation" value:@"Running"];
    if (!Matches(self.runtimeView, @"setNavigationDelegate:", @encode(void), @[@"@"]) || !Matches(self.runtimeView, @"loadRequest:", @encode(id), @[@"@"])) {
        [self navigationFailed:@"Navigation selector ABI unavailable"]; return;
    }
    ((SetObjectCall)objc_msgSend)(self.runtimeView, NSSelectorFromString(@"setNavigationDelegate:"), self);
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://example.com/"] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    ((LoadRequestCall)objc_msgSend)(self.runtimeView, NSSelectorFromString(@"loadRequest:"), request);
    NSUInteger token = ++self.generation;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (self && !self.finished && self.generation == token) [self navigationFailed:@"Navigation timeout (25s)"];
    });
}

- (void)navigationFailed:(NSString *)error {
    if (self.finished) return;
    [self state:@"HTTPS Navigation" value:@"Failed"];
    [self blockAfter:@"HTTPS Navigation" reason:error];
}

- (void)webView:(id)view didStartProvisionalNavigation:(id)navigation { [self record:@"didStartProvisionalNavigation"]; }
- (void)webView:(id)view didCommitNavigation:(id)navigation { [self record:@"didCommitNavigation"]; }
- (void)webView:(id)view didFailProvisionalNavigation:(id)navigation withError:(NSError *)error { [self navigationFailed:error.description]; }
- (void)webView:(id)view didFailNavigation:(id)navigation withError:(NSError *)error { [self navigationFailed:error.description]; }
- (void)webViewWebContentProcessDidTerminate:(id)view { [self navigationFailed:@"WebContent process terminated"]; }
- (void)webView:(id)view didFinishNavigation:(id)navigation {
    if (self.finished || ![self.states[@"HTTPS Navigation"] isEqual:@"Running"]) return;
    self.generation++;
    [self state:@"HTTPS Navigation" value:@"Passed"];
    [self state:@"JavaScript / DOM" value:@"Running"];
    if (!Matches(view, @"evaluateJavaScript:completionHandler:", @encode(void), @[@"@", @"@?"])) {
        [self state:@"JavaScript / DOM" value:@"Failed"];
        [self blockAfter:@"JavaScript / DOM" reason:@"JavaScript selector ABI unavailable"]; return;
    }
    NSString *script = @"(function(){ var fixed='kazumi-runtime-42'; var before=document.title; var p=document.createElement('p'); p.id='kazumi-runtime-probe'; p.textContent=fixed; document.body.appendChild(p); return {fixed:fixed, title:before, dom:document.getElementById(p.id).textContent, protocol:location.protocol}; })()";
    NSUInteger token = ++self.generation;
    __weak typeof(self) weakSelf = self;
    ((EvaluateCall)objc_msgSend)(view, NSSelectorFromString(@"evaluateJavaScript:completionHandler:"), script, ^(id result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self || self.finished || token != self.generation) return;
            BOOL passed = !error && [result isKindOfClass:NSDictionary.class] && [result[@"fixed"] isEqual:@"kazumi-runtime-42"] && [result[@"dom"] isEqual:@"kazumi-runtime-42"] && [result[@"protocol"] isEqual:@"https:"];
            [self record:[NSString stringWithFormat:@"JavaScript result=%@ error=%@", result, error]];
            [self state:@"JavaScript / DOM" value:passed ? @"Passed" : @"Failed"];
            if (!passed) {
                [self blockAfter:@"JavaScript / DOM" reason:@"JavaScript fixed value or DOM verification failed."];
                return;
            }
            [self record:@"Probes 6-7 deferred for review after first five; not claimed passed."];
            [self finish];
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (self && !self.finished && token == self.generation) {
            [self state:@"JavaScript / DOM" value:@"Failed"];
            [self blockAfter:@"JavaScript / DOM" reason:@"JavaScript timeout (10s)"];
        }
    });
}
@end
