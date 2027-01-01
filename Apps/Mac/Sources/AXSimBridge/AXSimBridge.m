#import "AXSimBridge.h"

#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSErrorDomain const AXSBErrorDomain = @"dev.akidon0000.ajimi.Bridge";

#pragma mark - Helpers

static NSError *AXSBMakeError(AXSBErrorCode code, NSString *message) {
    return [NSError errorWithDomain:AXSBErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

static id AXSBSend(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (target == nil || ![target respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static id AXSBSend1(id target, NSString *selectorName, id argument) {
    SEL selector = NSSelectorFromString(selectorName);
    if (target == nil || ![target respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL, id))objc_msgSend)(target, selector, argument);
}

static NSString *AXSBString(id value) {
    if (value == nil || value == [NSNull null]) {
        return nil;
    }
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSAttributedString class]]) {
        return [(NSAttributedString *)value string];
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)value stringValue];
    }
    return [value description];
}

/// フレームワークを 1 回だけ読み込む。失敗したら理由を返す。
static NSString *AXSBLoadFrameworks(NSString *developerDir) {
    static NSString *failure = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSString *> *paths = @[
            @"/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
            @"/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation",
        ];
        for (NSString *path in paths) {
            if (dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL) == NULL) {
                const char *reason = dlerror();
                failure = [NSString stringWithFormat:@"%@ を読み込めない: %s", path, reason ?: "unknown"];
                return;
            }
        }
    });
    return failure;
}

#pragma mark - Device

@interface AXSBDevice ()
@property (nonatomic, readonly) id simDevice;
- (instancetype)initWithSimDevice:(id)simDevice;
@end

@implementation AXSBDevice

- (instancetype)initWithSimDevice:(id)simDevice {
    self = [super init];
    if (self) {
        _simDevice = simDevice;
    }
    return self;
}

- (NSString *)udid {
    return [AXSBSend(self.simDevice, @"UDID") UUIDString] ?: @"";
}

- (NSString *)name {
    return AXSBString(AXSBSend(self.simDevice, @"name")) ?: @"";
}

- (NSString *)stateString {
    return AXSBString(AXSBSend(self.simDevice, @"stateString")) ?: @"";
}

- (NSString *)runtimeName {
    return AXSBString(AXSBSend(AXSBSend(self.simDevice, @"runtime"), @"name")) ?: @"";
}

- (NSString *)runtimeIdentifier {
    return AXSBString(AXSBSend(AXSBSend(self.simDevice, @"runtime"), @"identifier")) ?: @"";
}

- (NSString *)deviceTypeName {
    return AXSBString(AXSBSend(AXSBSend(self.simDevice, @"deviceType"), @"name")) ?: @"";
}

- (NSString *)dataPath {
    return AXSBString(AXSBSend(self.simDevice, @"dataPath")) ?: @"";
}

- (BOOL)isBooted {
    SEL selector = NSSelectorFromString(@"state");
    if (![self.simDevice respondsToSelector:selector]) {
        return NO;
    }
    // SimDeviceState: 3 = Booted
    return ((unsigned long long (*)(id, SEL))objc_msgSend)(self.simDevice, selector) == 3;
}

- (NSDate *)lastBootedAt {
    id value = AXSBSend(self.simDevice, @"lastBootedAt");
    return [value isKindOfClass:[NSDate class]] ? value : nil;
}

- (BOOL)isAvailable {
    SEL selector = NSSelectorFromString(@"available");
    if (![self.simDevice respondsToSelector:selector]) {
        return YES;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(self.simDevice, selector);
}

@end

#pragma mark - Service

@interface AXSBSimulatorService ()
@property (nonatomic, readonly) id deviceSet;
@end

@implementation AXSBSimulatorService

+ (AXSBSimulatorService *)serviceWithDeveloperDir:(NSString *)developerDir error:(NSError **)error {
    NSString *failure = AXSBLoadFrameworks(developerDir);
    if (failure != nil) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, failure);
        return nil;
    }
    Class contextClass = NSClassFromString(@"SimServiceContext");
    SEL contextSelector = NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:");
    if (contextClass == nil || ![contextClass respondsToSelector:contextSelector]) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, @"SimServiceContext が見つからない");
        return nil;
    }
    NSError *innerError = nil;
    id context = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(contextClass, contextSelector, developerDir, &innerError);
    if (context == nil) {
        if (error) *error = innerError ?: AXSBMakeError(AXSBErrorFrameworkMissing, @"CoreSimulator に接続できない");
        return nil;
    }
    id deviceSet = ((id (*)(id, SEL, NSError **))objc_msgSend)(context, NSSelectorFromString(@"defaultDeviceSetWithError:"), &innerError);
    if (deviceSet == nil) {
        if (error) *error = innerError ?: AXSBMakeError(AXSBErrorFrameworkMissing, @"デバイスの一覧を取れない");
        return nil;
    }
    AXSBSimulatorService *service = [[AXSBSimulatorService alloc] initWithDeviceSet:deviceSet];
    return service;
}

- (instancetype)initWithDeviceSet:(id)deviceSet {
    self = [super init];
    if (self) {
        _deviceSet = deviceSet;
    }
    return self;
}

- (NSArray<AXSBDevice *> *)devices {
    NSMutableArray<AXSBDevice *> *result = [NSMutableArray array];
    for (id simDevice in (NSArray *)AXSBSend(self.deviceSet, @"devices") ?: @[]) {
        [result addObject:[[AXSBDevice alloc] initWithSimDevice:simDevice]];
    }
    return result;
}

- (AXSBDevice *)deviceWithUDID:(NSString *)udid {
    for (AXSBDevice *device in [self devices]) {
        if ([device.udid caseInsensitiveCompare:udid] == NSOrderedSame) {
            return device;
        }
    }
    return nil;
}

@end

#pragma mark - Framebuffer

@interface AXSBFramebuffer ()
@property (nonatomic, readonly) id descriptor;
@property (nonatomic, readonly) NSUUID *callbackID;
@property (nonatomic) BOOL running;
@end

@implementation AXSBFramebuffer

- (instancetype)initWithDevice:(AXSBDevice *)device error:(NSError **)error {
    return [self initWithDevice:device pointSize:CGSizeZero error:error];
}

/// 本体の画面（displayClass が 0）か。外部ディスプレイや CarPlay は 1 以上になる。
static BOOL AXSBIsInternalDisplay(id descriptor) {
    id state = AXSBSend(descriptor, @"state");
    SEL selector = NSSelectorFromString(@"displayClass");
    if (state == nil || ![state respondsToSelector:selector]) {
        return YES;
    }
    return ((unsigned short (*)(id, SEL))objc_msgSend)(state, selector) == 0;
}

- (instancetype)initWithDevice:(AXSBDevice *)device pointSize:(CGSize)pointSize error:(NSError **)error {
    if (!device.isBooted) {
        if (error) *error = AXSBMakeError(AXSBErrorDeviceNotBooted, @"シミュレーターが起動していない");
        return nil;
    }
    id io = AXSBSend(device.simDevice, @"io");
    Protocol *renderable = objc_getProtocol("SimDisplayIOSurfaceRenderable");
    NSMutableArray *candidates = [NSMutableArray array];
    NSMutableArray *internal = [NSMutableArray array];
    for (id port in (NSArray *)AXSBSend(io, @"ioPorts") ?: @[]) {
        id descriptor = AXSBSend(port, @"descriptor");
        SEL sizeSelector = NSSelectorFromString(@"displaySize");
        if (descriptor == nil || renderable == nil || ![descriptor conformsToProtocol:renderable] || ![descriptor respondsToSelector:sizeSelector]) {
            continue;
        }
        CGSize size = ((CGSize (*)(id, SEL))objc_msgSend)(descriptor, sizeSelector);
        if (size.width <= 0 || size.height <= 0) {
            continue;
        }
        [candidates addObject:descriptor];
        if (AXSBIsInternalDisplay(descriptor)) {
            [internal addObject:descriptor];
        }
    }
    NSArray *pool = internal.count > 0 ? internal : candidates;
    // 画面が複数ある端末（iPhone Duo の内側と外側など）では、アクセシビリティのツリーの画面と形が合うものを選ぶ。
    // 形が分からなければ、いちばん大きい画面にする。
    id chosen = nil;
    double bestScore = DBL_MAX;
    for (id descriptor in pool) {
        CGSize size = ((CGSize (*)(id, SEL))objc_msgSend)(descriptor, NSSelectorFromString(@"displaySize"));
        double score = -(size.width * size.height);
        if (pointSize.width > 0 && pointSize.height > 0) {
            double aspectGap = fabs(size.width / size.height - pointSize.width / pointSize.height);
            score = aspectGap * 1e12 - size.width * size.height;
        }
        if (score < bestScore) {
            bestScore = score;
            chosen = descriptor;
        }
    }
    if (chosen == nil) {
        if (error) *error = AXSBMakeError(AXSBErrorFramebufferUnavailable, @"画面の IOSurface が見つからない");
        return nil;
    }
    self = [super init];
    if (self) {
        _descriptor = chosen;
        _callbackID = [NSUUID UUID];
    }
    return self;
}

- (IOSurfaceRef)surface {
    id surface = AXSBSend(self.descriptor, @"framebufferSurface");
    return (__bridge IOSurfaceRef)surface;
}

- (void)start {
    if (self.running) {
        return;
    }
    self.running = YES;
    __weak typeof(self) weakSelf = self;
    void (^notify)(void) = ^{
        void (^handler)(void) = weakSelf.frameHandler;
        if (handler) handler();
    };
    SEL damage = NSSelectorFromString(@"registerCallbackWithUUID:damageRectanglesCallback:");
    if ([self.descriptor respondsToSelector:damage]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(self.descriptor, damage, self.callbackID, ^(id rects) {
            notify();
        });
    }
    SEL surfaces = NSSelectorFromString(@"registerCallbackWithUUID:ioSurfacesChangeCallback:");
    if ([self.descriptor respondsToSelector:surfaces]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(self.descriptor, surfaces, self.callbackID, ^(id surface) {
            notify();
        });
    }
}

- (void)stop {
    if (!self.running) {
        return;
    }
    self.running = NO;
    AXSBSend1(self.descriptor, @"unregisterDamageRectanglesCallbackWithUUID:", self.callbackID);
    AXSBSend1(self.descriptor, @"unregisterIOSurfacesChangeCallbackWithUUID:", self.callbackID);
}

- (void)dealloc {
    [self stop];
}

- (CGImageRef)copyImage {
    IOSurfaceRef surface = self.surface;
    if (surface == NULL) {
        return NULL;
    }
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @NO}];
    });
    CIImage *image = [CIImage imageWithIOSurface:surface];
    return [context createCGImage:image fromRect:image.extent];
}

@end

#pragma mark - Accessibility

/// AXPTranslator が iOS 側へ要求を送るときに呼ぶ委譲先。トークンごとにデバイスを覚える。
@interface AXSBTranslationDelegate : NSObject
@property (nonatomic, readonly) NSMutableDictionary<NSString *, id> *devicesByToken;
@property (nonatomic, readonly) dispatch_queue_t replyQueue;
@end

@implementation AXSBTranslationDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _devicesByToken = [NSMutableDictionary dictionary];
        _replyQueue = dispatch_queue_create("dev.akidon0000.ajimi.ax-reply", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

- (id)accessibilityTranslationDelegateBridgeCallbackWithToken:(NSString *)token {
    id simDevice;
    @synchronized(self) {
        simDevice = self.devicesByToken[token];
    }
    dispatch_queue_t replyQueue = self.replyQueue;
    return ^id(id request) {
        Class responseClass = NSClassFromString(@"AXPTranslatorResponse");
        id empty = AXSBSend(responseClass, @"emptyResponse");
        SEL send = NSSelectorFromString(@"sendAccessibilityRequestAsync:completionQueue:completionHandler:");
        if (simDevice == nil || ![simDevice respondsToSelector:send]) {
            return empty;
        }
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block id response = nil;
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(simDevice, send, request, replyQueue, ^(id reply) {
            response = reply;
            dispatch_semaphore_signal(done);
        });
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC))) != 0) {
            return empty;
        }
        return response ?: empty;
    };
}

- (CGRect)accessibilityTranslationConvertPlatformFrameToSystem:(CGRect)rect withToken:(NSString *)token {
    return rect;
}

- (id)accessibilityTranslationRootParentWithToken:(NSString *)token {
    return nil;
}

@end

/// AXPTranslator は共有の 1 個しかないので、呼び出しはこのキューで順に流す。
static dispatch_queue_t AXSBTranslatorQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("dev.akidon0000.ajimi.translator", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static AXSBTranslationDelegate *AXSBSharedDelegate(void) {
    static AXSBTranslationDelegate *delegate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        delegate = [AXSBTranslationDelegate new];
        id translator = AXSBSend(NSClassFromString(@"AXPTranslator"), @"sharedInstance");
        if (translator != nil) {
            [translator setValue:@YES forKey:@"supportsDelegateTokens"];
            [translator setValue:@YES forKey:@"accessibilityEnabled"];
            AXSBSend1(translator, @"setBridgeTokenDelegate:", delegate);
        }
    });
    return delegate;
}

@interface AXSBAccessibilityClient ()
@property (nonatomic, readonly) AXSBDevice *device;
@property (nonatomic, readonly) NSString *token;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, id> *elements;
@end

// AXPTranslator が返す要素には、属性を名前で問い合わせる（accessibilityAttributeValue: など）。
// iOS 側の属性（AXTraits、AXiOSAssistiveTechnologyFocused など）は NSAccessibility プロトコルのメソッドに無く、
// 名前で聞く古い API でしか読めないので、非推奨の警告を承知で使う。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@implementation AXSBAccessibilityClient

- (instancetype)initWithDevice:(AXSBDevice *)device {
    self = [super init];
    if (self) {
        _device = device;
        _token = [NSUUID UUID].UUIDString;
        _elements = [NSMutableDictionary dictionary];
        AXSBTranslationDelegate *delegate = AXSBSharedDelegate();
        @synchronized(delegate) {
            delegate.devicesByToken[_token] = device.simDevice;
        }
    }
    return self;
}

- (void)dealloc {
    AXSBTranslationDelegate *delegate = AXSBSharedDelegate();
    @synchronized(delegate) {
        [delegate.devicesByToken removeObjectForKey:_token];
    }
}

- (id)translator {
    return AXSBSend(NSClassFromString(@"AXPTranslator"), @"sharedInstance");
}

- (id)platformElementForTranslation:(id)translation {
    if (translation == nil) {
        return nil;
    }
    [translation setValue:self.token forKey:@"bridgeDelegateToken"];
    return AXSBSend1([self translator], @"macPlatformElementFromTranslation:", translation);
}

- (id)applicationElementWithError:(NSError **)error {
    if (!self.device.isBooted) {
        if (error) *error = AXSBMakeError(AXSBErrorDeviceNotBooted, @"シミュレーターが起動していない");
        return nil;
    }
    SEL frontmost = NSSelectorFromString(@"frontmostApplicationWithDisplayId:bridgeDelegateToken:");
    id translator = [self translator];
    if (![translator respondsToSelector:frontmost]) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, @"AXPTranslator が見つからない");
        return nil;
    }
    id translation = ((id (*)(id, SEL, unsigned int, id))objc_msgSend)(translator, frontmost, 0, self.token);
    id element = [self platformElementForTranslation:translation];
    if (element == nil) {
        if (error) *error = AXSBMakeError(AXSBErrorNoFrontmostApplication, @"最前面のアプリのアクセシビリティ情報を取れない");
    }
    return element;
}

static NSString *AXSBElementID(id element) {
    id translation = AXSBSend(element, @"translation");
    if (translation == nil) {
        return [NSString stringWithFormat:@"ptr-%p", element];
    }
    int pid = ((int (*)(id, SEL))objc_msgSend)(translation, NSSelectorFromString(@"pid"));
    unsigned long long objectID = ((unsigned long long (*)(id, SEL))objc_msgSend)(translation, NSSelectorFromString(@"objectID"));
    return [NSString stringWithFormat:@"%d-%llu", pid, objectID];
}

static NSArray *AXSBArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static id AXSBAttribute(id element, NSString *name) {
    @try {
        return [element accessibilityAttributeValue:name];
    } @catch (NSException *exception) {
        return nil;
    }
}

- (NSMutableDictionary<NSString *, id> *)describeElement:(id)element {
    NSMutableDictionary<NSString *, id> *node = [NSMutableDictionary dictionary];
    NSString *elementID = AXSBElementID(element);
    self.elements[elementID] = element;
    node[@"id"] = elementID;

    NSDictionary<NSString *, NSString *> *stringAttributes = @{
        @"role": @"AXRole",
        @"subrole": @"AXSubrole",
        @"roleDescription": @"AXRoleDescription",
        @"label": @"AXDescription",
        @"value": @"AXValue",
        @"hint": @"AXHelp",
        @"identifier": @"AXIdentifier",
        @"placeholder": @"AXPlaceholderValue",
        @"className": @"AXClassName",
        @"traitsDescription": @"AXTraitsAsHumanReadableDescription",
        @"language": @"AXLanguage",
        @"viewController": @"AXViewControllerDescription",
    };
    [stringAttributes enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *attribute, BOOL *stop) {
        NSString *value = AXSBString(AXSBAttribute(element, attribute));
        if (value.length > 0) {
            node[key] = value;
        }
    }];
    if (node[@"label"] == nil) {
        NSString *label = AXSBString([element accessibilityLabel]);
        if (label.length > 0) node[@"label"] = label;
    }
    if (node[@"role"] == nil) {
        NSString *role = AXSBString([element accessibilityRole]);
        if (role.length > 0) node[@"role"] = role;
    }

    CGRect frame = [element accessibilityFrame];
    node[@"frame"] = @[@(frame.origin.x), @(frame.origin.y), @(frame.size.width), @(frame.size.height)];

    id traits = AXSBAttribute(element, @"AXTraits");
    if ([traits isKindOfClass:[NSNumber class]]) {
        node[@"traits"] = traits;
    }
    for (NSString *flag in @[@"AXEnabled", @"AXSelected", @"AXiOSAssistiveTechnologyFocused", @"AXExpanded"]) {
        id value = AXSBAttribute(element, flag);
        if ([value isKindOfClass:[NSNumber class]]) {
            node[flag] = value;
        }
    }
    id headingLevel = AXSBAttribute(element, @"AXHeadingLevel");
    if ([headingLevel isKindOfClass:[NSNumber class]]) {
        node[@"headingLevel"] = headingLevel;
    }
    NSMutableArray<NSString *> *customContent = [NSMutableArray array];
    for (id item in AXSBArray(AXSBAttribute(element, @"AXCustomContent")) ?: @[]) {
        NSString *label = AXSBString(AXSBSend(item, @"label"));
        NSString *value = AXSBString(AXSBSend(item, @"value"));
        if (label.length > 0 || value.length > 0) {
            [customContent addObject:[NSString stringWithFormat:@"%@\t%@", label ?: @"", value ?: @""]];
        }
    }
    if (customContent.count > 0) node[@"customContent"] = customContent;
    NSMutableArray<NSString *> *inputLabels = [NSMutableArray array];
    for (id item in AXSBArray(AXSBAttribute(element, @"AXUserInputLabels")) ?: @[]) {
        NSString *label = AXSBString(item);
        if (label.length > 0) [inputLabels addObject:label];
    }
    if (inputLabels.count > 0) node[@"userInputLabels"] = inputLabels;
    NSArray *actions = AXSBArray([element accessibilityActionNames]);
    if (actions.count > 0) node[@"actions"] = actions;
    return node;
}

- (NSMutableDictionary<NSString *, id> *)walk:(id)element depth:(NSInteger)depth maxDepth:(NSInteger)maxDepth count:(NSInteger *)count {
    NSMutableDictionary<NSString *, id> *node = [self describeElement:element];
    *count += 1;
    if (depth >= maxDepth || *count > 4000) {
        return node;
    }
    NSArray *children = AXSBArray(AXSBAttribute(element, @"AXChildren"));
    NSArray *navigation = AXSBArray(AXSBAttribute(element, @"AXChildrenInNavigationOrder"));
    if (navigation.count > 0) {
        NSMutableArray<NSString *> *order = [NSMutableArray array];
        for (id child in navigation) {
            [order addObject:AXSBElementID(child)];
        }
        node[@"navigationOrder"] = order;
    }
    NSMutableArray *childNodes = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    // AXChildren に無く、ナビゲーション順にだけ出てくる要素も拾う
    NSMutableArray *all = [NSMutableArray arrayWithArray:children ?: @[]];
    [all addObjectsFromArray:navigation ?: @[]];
    for (id child in all) {
        NSString *childID = AXSBElementID(child);
        if ([seen containsObject:childID]) continue;
        [seen addObject:childID];
        [childNodes addObject:[self walk:child depth:depth + 1 maxDepth:maxDepth count:count]];
    }
    if (childNodes.count > 0) node[@"children"] = childNodes;
    return node;
}

- (NSDictionary<NSString *, id> *)snapshotWithMaxDepth:(NSInteger)maxDepth error:(NSError **)error {
    __block NSDictionary *result = nil;
    __block NSError *innerError = nil;
    dispatch_sync(AXSBTranslatorQueue(), ^{
        [self.elements removeAllObjects];
        id application = [self applicationElementWithError:&innerError];
        if (application == nil) return;
        NSInteger count = 0;
        NSMutableDictionary *root = [self walk:application depth:0 maxDepth:maxDepth count:&count];
        // 本物の VoiceOver などの支援技術のカーソルがいる要素
        for (NSString *attribute in @[@"AXFocusedUIElement", @"_AXFocusedOpaqueElement"]) {
            id focused = AXSBAttribute(application, attribute);
            if (focused != nil && ![focused isKindOfClass:[NSNumber class]] && ![focused isKindOfClass:[NSString class]]) {
                root[[attribute isEqualToString:@"AXFocusedUIElement"] ? @"focusedElementID" : @"focusedOpaqueElementID"] = AXSBElementID(focused);
            }
        }
        result = root;
    });
    if (result == nil && error) *error = innerError;
    return result;
}

- (NSDictionary<NSString *, id> *)elementAtPoint:(CGPoint)point error:(NSError **)error {
    __block NSDictionary *result = nil;
    dispatch_sync(AXSBTranslatorQueue(), ^{
        SEL selector = NSSelectorFromString(@"objectAtPoint:displayId:bridgeDelegateToken:");
        id translator = [self translator];
        if (![translator respondsToSelector:selector]) return;
        id translation = ((id (*)(id, SEL, CGPoint, unsigned int, id))objc_msgSend)(translator, selector, point, 0, self.token);
        id element = [self platformElementForTranslation:translation];
        if (element != nil) {
            result = [self describeElement:element];
        }
    });
    if (result == nil && error) *error = AXSBMakeError(AXSBErrorElementNotFound, @"その位置に要素が無い");
    return result;
}

- (BOOL)performAction:(NSString *)action onElement:(NSString *)elementID error:(NSError **)error {
    __block BOOL found = NO;
    dispatch_sync(AXSBTranslatorQueue(), ^{
        id element = self.elements[elementID];
        if (element == nil) return;
        found = YES;
        if ([action isEqualToString:@"AXPress"]) {
            [element accessibilityPerformPress];
        } else {
            [element accessibilityPerformAction:action];
        }
    });
    if (!found && error) *error = AXSBMakeError(AXSBErrorElementNotFound, @"要素が見つからない。ツリーを取り直す");
    return found;
}

- (BOOL)setValue:(NSString *)value onElement:(NSString *)elementID error:(NSError **)error {
    __block BOOL found = NO;
    dispatch_sync(AXSBTranslatorQueue(), ^{
        id element = self.elements[elementID];
        if (element == nil) return;
        found = YES;
        [element accessibilitySetValue:value forAttribute:@"AXValue"];
    });
    if (!found && error) *error = AXSBMakeError(AXSBErrorElementNotFound, @"要素が見つからない。ツリーを取り直す");
    return found;
}

@end

#pragma clang diagnostic pop

#pragma mark - HID (dtuhidd)

#import <IOKit/IOCFSerialize.h>
#import <xpc/xpc.h>

typedef xpc_endpoint_t (*AXSBEndpointCreate)(mach_port_t);
typedef void (*AXSBEnableSim2Host)(xpc_connection_t);

static NSString *const AXSBDigitizerService = @"com.apple.coredevice.feature.remote.hid.digitizer";
static NSString *const AXSBButtonService = @"com.apple.coredevice.feature.remote.hid.button";
static NSString *const AXSBKeyboardService = @"com.apple.coredevice.feature.remote.hid.keyboard";
static NSString *const AXSBVendorDefinedService = @"com.apple.coredevice.feature.remote.hid.vendordefined";

static xpc_object_t AXSBPoint(CGPoint point) {
    xpc_object_t dictionary = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_double(dictionary, "x", point.x);
    xpc_dictionary_set_double(dictionary, "y", point.y);
    return dictionary;
}

static xpc_object_t AXSBMessage(const char *type, xpc_object_t payload) {
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(message, "messageType", type);
    xpc_dictionary_set_value(message, "payload", payload);
    return message;
}

@interface AXSBHIDClient ()
@property (nonatomic, readonly) AXSBDevice *device;
/// 接続は sendQueue の上でだけ作り、差し替える。
@property (nonatomic) xpc_connection_t digitizer;
@property (nonatomic) xpc_connection_t button;
@property (nonatomic) xpc_connection_t keyboard;
@property (nonatomic) xpc_connection_t vendorDefined;
/// XPC の受け口（返事と切断の知らせ）。sendQueue とは別にしないと、準備を待つあいだに返事を受けられない。
@property (nonatomic, readonly) dispatch_queue_t queue;
/// 接続と送信を順に流す。送る側（メインスレッドなど）は、準備を待たずにすぐ戻る。
@property (nonatomic, readonly) dispatch_queue_t sendQueue;
/// 直前に積んだ時刻と、直前に送った時刻。sendQueue の上でだけ触る。
@property (nonatomic) CFAbsoluteTime previousEnqueuedAt;
@property (nonatomic) CFAbsoluteTime previousSentAt;
@end

@implementation AXSBHIDClient

- (instancetype)initWithDevice:(AXSBDevice *)device error:(NSError **)error {
    if (!device.isBooted) {
        if (error) *error = AXSBMakeError(AXSBErrorDeviceNotBooted, @"シミュレーターが起動していない");
        return nil;
    }
    self = [super init];
    if (self) {
        _device = device;
        _queue = dispatch_queue_create("dev.akidon0000.ajimi.hid", DISPATCH_QUEUE_SERIAL);
        _sendQueue = dispatch_queue_create("dev.akidon0000.ajimi.hid.send", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    [self invalidate];
}

- (void)invalidate {
    if (_digitizer) xpc_connection_cancel(_digitizer);
    if (_button) xpc_connection_cancel(_button);
    if (_keyboard) xpc_connection_cancel(_keyboard);
    if (_vendorDefined) xpc_connection_cancel(_vendorDefined);
    _digitizer = nil;
    _button = nil;
    _keyboard = nil;
    _vendorDefined = nil;
}

/// シミュレーターの中のサービスへ、ホストからつなぐ。sim2host を有効にしないと、メッセージが黙って捨てられる。
/// sendQueue の上で呼ぶ。dtuhidd がセッションを始めるまで待ってから返す。
- (xpc_connection_t)connectToService:(NSString *)service error:(NSError **)error {
    static AXSBEndpointCreate createEndpoint;
    static AXSBEnableSim2Host enableSim2Host;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        createEndpoint = (AXSBEndpointCreate)dlsym(RTLD_DEFAULT, "xpc_endpoint_create_mach_port_4sim");
        enableSim2Host = (AXSBEnableSim2Host)dlsym(RTLD_DEFAULT, "xpc_connection_enable_sim2host_4sim");
    });
    if (createEndpoint == NULL || enableSim2Host == NULL) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, @"xpc の _4sim 関数が見つからない");
        return nil;
    }
    SEL lookup = NSSelectorFromString(@"lookup:error:");
    if (![self.device.simDevice respondsToSelector:lookup]) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, @"SimDevice lookup:error: が見つからない");
        return nil;
    }
    NSError *lookupError = nil;
    mach_port_t port = ((mach_port_t (*)(id, SEL, id, NSError **))objc_msgSend)(self.device.simDevice, lookup, service, &lookupError);
    if (port == MACH_PORT_NULL) {
        if (error) *error = lookupError ?: AXSBMakeError(AXSBErrorFrameworkMissing, [NSString stringWithFormat:@"%@ が見つからない", service]);
        return nil;
    }
    xpc_endpoint_t endpoint = createEndpoint(port);
    xpc_connection_t connection = xpc_connection_create_from_endpoint(endpoint);
    xpc_connection_set_target_queue(connection, self.queue);
    __weak typeof(self) weakSelf = self;
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
        // 切れたら次の送信でつなぎ直す。接続の差し替えは sendQueue の上で行う
        if (xpc_get_type(event) != XPC_TYPE_ERROR) return;
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        dispatch_async(strongSelf.sendQueue, ^{
            if (strongSelf->_digitizer == connection) strongSelf->_digitizer = nil;
            if (strongSelf->_button == connection) strongSelf->_button = nil;
            if (strongSelf->_keyboard == connection) strongSelf->_keyboard = nil;
            if (strongSelf->_vendorDefined == connection) strongSelf->_vendorDefined = nil;
        });
    });
    enableSim2Host(connection);
    xpc_connection_resume(connection);
    // 最初のメッセージで、dtuhidd がセッションと仮想の入力装置を作る。それまでに送った指の操作は溜まっていて、
    // セッションが始まった瞬間にまとめて流れるので、押す・離すの間が無くなり、タップとして届かない。
    // 作り終わるまでの時間は 1.5〜13 秒とばらついた（2026-11-23、dtuhidd のログの「Began session」）。
    // dtuhidd は返事をしないが、返事の要るメッセージを処理すると、こちらには返事の代わりに中断の知らせが届く。
    // その時刻がセッションの始まりと合ったので、それを待つ（届かなくても 15 秒で先へ進む）
    dispatch_semaphore_t handled = dispatch_semaphore_create(0);
    xpc_connection_send_message_with_reply(connection, AXSBMessage("IndigoKeyboardConfigureEvent", xpc_dictionary_create(NULL, NULL, 0)), self.queue, ^(xpc_object_t reply) {
        dispatch_semaphore_signal(handled);
    });
    dispatch_semaphore_wait(handled, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
    return connection;
}

/// 接続が無ければつなぐ。sendQueue の上で呼ぶ。
- (xpc_connection_t)connection:(xpc_connection_t __strong *)slot service:(NSString *)service error:(NSError **)error {
    if (*slot == nil) {
        *slot = [self connectToService:service error:error];
    }
    return *slot;
}

- (BOOL)prepareWithError:(NSError **)error {
    return [self prepareTouchWithError:error] && [self prepareButtonsWithError:error];
}

- (BOOL)prepareTouchWithError:(NSError **)error {
    return [self prepareSlot:&_digitizer service:AXSBDigitizerService error:error];
}

- (BOOL)prepareButtonsWithError:(NSError **)error {
    return [self prepareSlot:&_button service:AXSBButtonService error:error];
}

- (BOOL)prepareKeyboardWithError:(NSError **)error {
    return [self prepareSlot:&_keyboard service:AXSBKeyboardService error:error];
}

/// sendQueue の上でつなぎ、準備ができるまで待つ。
- (BOOL)prepareSlot:(xpc_connection_t __strong *)slot service:(NSString *)service error:(NSError **)error {
    __block BOOL ready = NO;
    __block NSError *innerError = nil;
    dispatch_sync(self.sendQueue, ^{
        NSError *connectError = nil;
        ready = [self connection:slot service:service error:&connectError] != nil;
        innerError = connectError;
    });
    if (!ready && error) *error = innerError;
    return ready;
}

- (void)waitUntilSent {
    dispatch_sync(self.sendQueue, ^{});
}

/// 送るメッセージを sendQueue に積む。つないでいなければ、つないで準備ができてから送る。
- (void)enqueueMessage:(xpc_object_t)message slot:(xpc_connection_t __strong *)slot service:(NSString *)service {
    CFAbsoluteTime enqueuedAt = CFAbsoluteTimeGetCurrent();
    dispatch_async(self.sendQueue, ^{
        xpc_connection_t connection = [self connection:slot service:service error:NULL];
        if (connection == nil) return;
        // 準備を待つあいだに溜まった操作は、積んだときの間隔を守って送る（1 秒まで）。
        // まとめて流すと、押す・離すの間が無くなってタップにならない。溜まっていなければ、待たずにすぐ送る
        if (self.previousSentAt > 0) {
            CFAbsoluteTime gap = MIN(enqueuedAt - self.previousEnqueuedAt, 1.0);
            CFAbsoluteTime sinceSent = CFAbsoluteTimeGetCurrent() - self.previousSentAt;
            if (gap > sinceSent) {
                usleep((useconds_t)((gap - sinceSent) * 1000000));
            }
        }
        xpc_connection_send_message(connection, message);
        self.previousEnqueuedAt = enqueuedAt;
        self.previousSentAt = CFAbsoluteTimeGetCurrent();
    });
}

- (BOOL)sendTouchPointOne:(CGPoint)pointOne pointTwo:(CGPoint)pointTwo hasPointTwo:(BOOL)hasPointTwo eventType:(uint64_t)eventType edge:(uint64_t)edge screenID:(uint64_t)screenID error:(NSError **)error {
    xpc_object_t payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_value(payload, "pointOne", AXSBPoint(pointOne));
    if (hasPointTwo) {
        xpc_dictionary_set_value(payload, "pointTwo", AXSBPoint(pointTwo));
    }
    xpc_dictionary_set_uint64(payload, "eventType", eventType);
    xpc_dictionary_set_uint64(payload, "edge", edge);
    // 画面の番号（simctl の --display と同じ）。1 が主画面で、iPhone Duo の内側は 3
    xpc_dictionary_set_uint64(payload, "target", screenID);
    [self enqueueMessage:AXSBMessage("IndigoDigitizerEvent", payload) slot:&_digitizer service:AXSBDigitizerService];
    return YES;
}

- (BOOL)sendButtonUsagePage:(uint64_t)usagePage usageCode:(uint64_t)usageCode down:(BOOL)down error:(NSError **)error {
    xpc_object_t payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(payload, "usagePage", usagePage);
    xpc_dictionary_set_uint64(payload, "usageCode", usageCode);
    // HIDButtonState: 1 = 押す、2 = 離す
    xpc_dictionary_set_uint64(payload, "state", down ? 1 : 2);
    [self enqueueMessage:AXSBMessage("IndigoButtonEvent", payload) slot:&_button service:AXSBButtonService];
    return YES;
}

- (BOOL)sendKeyboardUsage:(uint64_t)usageCode down:(BOOL)down error:(NSError **)error {
    xpc_object_t payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(payload, "usagePage", 0x07);
    xpc_dictionary_set_uint64(payload, "usageCode", usageCode);
    xpc_dictionary_set_uint64(payload, "state", down ? 1 : 2);
    [self enqueueMessage:AXSBMessage("IndigoKeyboardButtonEvent", payload) slot:&_keyboard service:AXSBKeyboardService];
    return YES;
}

- (BOOL)sendHingeAngle:(double)degrees error:(NSError **)error {
    NSDictionary *control = @{
        @"provider": @"com.apple.Virtualization.VirtualMachines",
        @"source": @"hinge-slider-control",
        @"type": @"range",
        @"value": @(MIN(MAX(degrees, 0), 180)),
    };
    NSData *data = CFBridgingRelease(IOCFSerialize((__bridge CFTypeRef)control, kIOCFSerializeToBinary));
    if (data == nil) {
        if (error) *error = AXSBMakeError(AXSBErrorFrameworkMissing, @"開き具合を送る形にできない");
        return NO;
    }
    xpc_object_t payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(payload, "usagePage", 0xFF61);
    xpc_dictionary_set_uint64(payload, "usage", 0x5B);
    xpc_dictionary_set_uint64(payload, "version", 0);
    xpc_dictionary_set_data(payload, "data", data.bytes, data.length);
    [self enqueueMessage:AXSBMessage("IndigoVendorDefinedEvent", payload) slot:&_vendorDefined service:AXSBVendorDefinedService];
    return YES;
}

@end
