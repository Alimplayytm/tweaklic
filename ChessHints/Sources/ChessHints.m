#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

// No Substrate, private entitlements, code patching or app-engine interference.
// These signatures were recovered from Chess 4.10.40 (25015).
static NSInvocation *CHInvocation(id object, NSString *name, NSUInteger arguments,
                                 char returnType) {
    SEL selector = NSSelectorFromString(name);
    if (![object respondsToSelector:selector]) return nil;
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != arguments + 2 ||
        signature.methodReturnType[0] != returnType) return nil;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = object;
    invocation.selector = selector;
    return invocation;
}

static id CHObject(id object, NSString *name) {
    NSInvocation *invocation = CHInvocation(object, name, 0, '@');
    if (!invocation) return nil;
    [invocation invoke];
    __unsafe_unretained id result = nil;
    [invocation getReturnValue:&result];
    return result;
}

static BOOL CHBool(id object, NSString *name) {
    NSInvocation *invocation = CHInvocation(object, name, 0, 'B');
    if (!invocation) return NO;
    [invocation invoke];
    BOOL result = NO;
    [invocation getReturnValue:&result];
    return result;
}

static NSString *CHFullFEN(UIView *board) {
    id game = CHObject(board, @"chessGame");
    NSString *selector = @"fenForCurrentPosition:flipped:requirePlayerToMove:"
        "requireCastlingRights:requireEPSquare:requireMovesWithoutProgress:requirePlyCount:";
    NSInvocation *call = CHInvocation(game, selector, 7, '@');
    if (!call) return nil;
    // Full, unflipped model position; never derive castling/EP from piece placement.
    BOOL values[] = { YES, NO, YES, YES, YES, YES, YES };
    for (NSUInteger i = 0; i < 7; ++i) {
        if (strcmp([call.methodSignature getArgumentTypeAtIndex:i + 2], @encode(BOOL))) {
            return nil;
        }
        [call setArgument:&values[i] atIndex:i + 2];
    }
    [call invoke];
    __unsafe_unretained id value = nil;
    [call getReturnValue:&value];
    return [value isKindOfClass:NSString.class] ? [value copy] : nil;
}

@interface CHPassView : UIView
@end
@implementation CHPassView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface CHHints : NSObject <WKScriptMessageHandler, WKNavigationDelegate>
@property(nonatomic, strong) CHPassView *overlay;
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) WKWebView *web;
@property(nonatomic, strong) UIButton *button;
@property(nonatomic, strong) CAShapeLayer *arrow;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, weak) UIView *board;
@property(nonatomic, weak) UIWindow *host;
@property(nonatomic, copy) NSString *candidate;
@property(nonatomic, copy) NSString *lastSnapshot;
@property(nonatomic, copy) NSString *move;
@property(nonatomic, copy) NSString *moveFEN;
@property(nonatomic) BOOL loaded;
@property(nonatomic) BOOL expanded;
@property(nonatomic) BOOL flipped;
@property(nonatomic) BOOL draggingBoard;
@end

@implementation CHHints
- (instancetype)init {
    if ((self = [super init])) {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(resume) name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(pause) name:UIApplicationWillResignActiveNotification object:nil];
        [self resume];
    }
    return self;
}
- (void)resume {
    if (self.timer) return;
    __weak CHHints *weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        [weakSelf tick];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self send:@"window.ChessHints && window.ChessHints.resume()"];
}
- (void)pause {
    [self.timer invalidate];
    self.timer = nil;
    self.arrow.path = nil;
    self.lastSnapshot = nil;
    [self send:@"window.ChessHints && window.ChessHints.pause()"];
}
- (void)send:(NSString *)javascript {
    if (self.loaded) [self.web evaluateJavaScript:javascript completionHandler:nil];
}
- (UIWindow *)appWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && window.windowLevel == UIWindowLevelNormal) return window;
        }
    }
    return nil;
}
- (void)install:(UIWindow *)window {
    if (self.overlay) {
        [self.overlay removeFromSuperview];
        self.overlay.frame = window.bounds;
        [window addSubview:self.overlay];
        self.host = window;
        self.lastSnapshot = nil;
        return;
    }
    self.host = window;
    self.overlay = [[CHPassView alloc] initWithFrame:window.bounds];
    self.overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:self.overlay];
    self.arrow = [CAShapeLayer layer];
    self.arrow.fillColor = UIColor.clearColor.CGColor;
    self.arrow.strokeColor = [UIColor colorWithRed:0.3 green:1 blue:0.72 alpha:0.85].CGColor;
    self.arrow.lineWidth = 7;
    self.arrow.lineCap = kCALineCapRound;
    self.arrow.lineJoin = kCALineJoinRound;
    [self.overlay.layer addSublayer:self.arrow];

    self.button = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.button setTitle:@"♟" forState:UIControlStateNormal];
    self.button.titleLabel.font = [UIFont systemFontOfSize:28];
    self.button.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.95];
    self.button.tintColor = [UIColor colorWithRed:0.4 green:1 blue:0.75 alpha:1];
    self.button.layer.cornerRadius = 24;
    self.button.accessibilityLabel = @"Chess Hints";
    self.button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    self.button.frame = CGRectMake(window.bounds.size.width - 62,
                                  window.bounds.size.height - window.safeAreaInsets.bottom - 65, 48, 48);
    [self.button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [self.overlay addSubview:self.button];

    self.panel = [[UIView alloc] initWithFrame:CGRectMake(12, window.safeAreaInsets.top + 12,
                                                        MIN(350, window.bounds.size.width - 24), 460)];
    self.panel.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.98];
    self.panel.layer.cornerRadius = 16;
    self.panel.clipsToBounds = YES;
    self.panel.hidden = YES;
    [self.overlay addSubview:self.panel];
    UILabel *handle = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.panel.bounds.size.width, 30)];
    handle.text = @"Chess Hints  ·  перетащить";
    handle.textAlignment = NSTextAlignmentCenter;
    handle.textColor = UIColor.whiteColor;
    handle.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    handle.userInteractionEnabled = YES;
    handle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [handle addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [self.panel addSubview:handle];

    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    [config.userContentController addScriptMessageHandler:self name:@"hints"];
    self.web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 30, self.panel.bounds.size.width, 430)
                                configuration:config];
    self.web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.web.opaque = NO;
    self.web.backgroundColor = self.panel.backgroundColor;
    self.web.navigationDelegate = self;
    [self.panel addSubview:self.web];
    NSURL *url = [NSBundle.mainBundle URLForResource:@"panel" withExtension:@"html" subdirectory:@"ChessHints.bundle"];
    if (url) {
        [self.web loadFileURL:url allowingReadAccessToURL:[url URLByDeletingLastPathComponent]];
    } else {
        [self.web loadHTMLString:@"<p style='color:white'>Missing ChessHints.bundle/panel.html. Run make assets.</p>"
                        baseURL:nil];
    }
}
- (void)toggle {
    self.expanded = !self.expanded;
    self.panel.hidden = !self.expanded;
    self.web.frame = CGRectMake(0, 30, self.panel.bounds.size.width,
                               self.panel.bounds.size.height - 30);
}
- (void)drag:(UIPanGestureRecognizer *)gesture {
    CGPoint delta = [gesture translationInView:self.overlay];
    CGRect frame = self.panel.frame;
    frame.origin.x += delta.x;
    frame.origin.y += delta.y;
    frame.origin.x = MAX(0, MIN(frame.origin.x, self.overlay.bounds.size.width - frame.size.width));
    frame.origin.y = MAX(self.host.safeAreaInsets.top,
                         MIN(frame.origin.y, self.overlay.bounds.size.height - 60));
    self.panel.frame = frame;
    [gesture setTranslation:CGPointZero inView:self.overlay];
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    self.loaded = YES;
    self.lastSnapshot = nil;
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    self.loaded = NO;
    self.lastSnapshot = nil;
    self.arrow.path = nil;
    [webView reload];
}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))handler {
    // Engine and panel are local; never navigate to a remote page.
    handler(action.request.URL.isFileURL || [action.request.URL.scheme isEqual:@"about"]
            ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)findBoard:(UIView *)root best:(UIView * __strong *)best area:(CGFloat *)area {
    if (root == self.overlay || root.hidden || root.alpha < 0.05) return;
    Class cls = NSClassFromString(@"CHBoardView");
    if (cls && [root isKindOfClass:cls]) {
        CGRect rect = [root convertRect:root.bounds toView:self.host];
        CGFloat visible = CGRectGetWidth(CGRectIntersection(rect, self.host.bounds)) *
                          CGRectGetHeight(CGRectIntersection(rect, self.host.bounds));
        if (isfinite(visible) && visible > *area && visible > 10000) {
            *best = root;
            *area = visible;
        }
    }
    for (UIView *child in root.subviews) [self findBoard:child best:best area:area];
}
- (void)tick {
    UIWindow *window = [self appWindow];
    if (!window) return;
    if (self.host != window) [self install:window];
    CGRect panelFrame = self.panel.frame;
    panelFrame.size.width = MIN(350, window.bounds.size.width - 24);
    panelFrame.size.height = MIN(460, window.bounds.size.height -
                                window.safeAreaInsets.top - window.safeAreaInsets.bottom - 24);
    panelFrame.origin.x = MAX(0, MIN(panelFrame.origin.x,
                                     window.bounds.size.width - panelFrame.size.width));
    panelFrame.origin.y = MAX(window.safeAreaInsets.top,
                              MIN(panelFrame.origin.y, window.bounds.size.height -
                                  window.safeAreaInsets.bottom - panelFrame.size.height));
    self.panel.frame = panelFrame;
    [window bringSubviewToFront:self.overlay];
    UIView *best = nil;
    CGFloat area = 0;
    [self findBoard:window best:&best area:&area];
    NSString *fen = nil;
    NSString *status = @"Нет поддерживаемой доски. Можно ввести FEN вручную.";
    @try {
        if (best && !CHBool(best, @"is960")) {
            self.draggingBoard = CHBool(best, @"touchesBegan") || CHBool(best, @"isAnimatingMove");
            if (!self.draggingBoard) fen = CHFullFEN(best);
            self.flipped = CHBool(best, @"isFlipped");
            status = self.draggingBoard ? @"Ожидание окончания хода…" : @"Адаптер FEN не вернул позицию.";
        } else if (best) {
            status = @"Chess960 не поддерживается.";
        }
    } @catch (NSException *exception) {
        status = @"Адаптер несовместим с этой доской. Используйте ручной FEN.";
        NSLog(@"[ChessHints] Adapter: %@", exception.name);
    }
    if (self.board != best) {
        self.board = best;
        self.candidate = nil;
        self.lastSnapshot = nil;
        self.move = nil;
    }
    // Require two identical complete model reads, including after castling animations.
    NSString *key = [NSString stringWithFormat:@"%p|%@", (__bridge void *)best, fen ?: @""];
    BOOL stable = fen && [self.candidate isEqual:key];
    self.candidate = key;
    NSDictionary *snapshot = stable
        ? @{@"fen": fen, @"source": key, @"flipped": @(self.flipped)}
        : @{@"fen": NSNull.null, @"status": fen ? @"Проверка позиции…" : status};
    NSData *data = [NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (self.loaded && ![json isEqual:self.lastSnapshot]) {
        self.lastSnapshot = json;
        [self send:[NSString stringWithFormat:@"window.ChessHints.update(%@)", json]];
    }
    if (!stable || ![fen isEqual:self.moveFEN]) self.arrow.path = nil;
    else [self drawArrow];
}
- (void)drawArrow {
    if (!self.board || self.move.length < 4 || self.draggingBoard) {
        self.arrow.path = nil;
        return;
    }
    CGRect rect = [self.board convertRect:self.board.bounds toView:self.overlay];
    CGPoint points[2];
    for (NSUInteger i = 0; i < 2; i++) {
        int file = [self.move characterAtIndex:i * 2] - 'a';
        int rank = [self.move characterAtIndex:i * 2 + 1] - '1';
        if (file < 0 || file > 7 || rank < 0 || rank > 7) return;
        CGFloat x = self.flipped ? 7 - file : file;
        CGFloat y = self.flipped ? rank : 7 - rank;
        points[i] = CGPointMake(rect.origin.x + (x + 0.5) * rect.size.width / 8,
                                rect.origin.y + (y + 0.5) * rect.size.height / 8);
    }
    CGFloat angle = atan2(points[1].y - points[0].y, points[1].x - points[0].x);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:points[0]];
    [path addLineToPoint:points[1]];
    for (int i = -1; i <= 1; i += 2) {
        [path moveToPoint:points[1]];
        [path addLineToPoint:CGPointMake(points[1].x - 17 * cos(angle + i * 0.5),
                                         points[1].y - 17 * sin(angle + i * 0.5))];
    }
    self.arrow.path = path.CGPath;
}
- (void)userContentController:(WKUserContentController *)controller
     didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.isMainFrame || ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *body = message.body;
    if ([body[@"type"] isEqual:@"move"]) {
        self.move = [body[@"move"] isKindOfClass:NSString.class] ? body[@"move"] : nil;
        self.moveFEN = [body[@"fen"] isKindOfClass:NSString.class] ? body[@"fen"] : nil;
        if (!self.move) self.arrow.path = nil;
    } else if ([body[@"type"] isEqual:@"close"]) {
        if (self.expanded) [self toggle];
    }
}
@end

__attribute__((constructor)) static void CHStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // AltStore can rewrite the bundle identifier when signing.
        if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleExecutable"] isEqual:@"Chess"]) return;
        static CHHints *hints;
        hints = [CHHints new];
        NSLog(@"[ChessHints] Loaded %@", hints);
    });
}
