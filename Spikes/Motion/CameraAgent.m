// アプリに差し込む dylib。AVCaptureSession に、共有ファイルの映像を流す（試作）。
// AXSimulator（akidon0000/ax-simulator）の HelperSources+Camera*.swift を写し、共有ファイルを端末ごとに分けたもの。
// 共有ファイルは /tmp/wis-motion/<端末の UDID>-camera.bin。書くのは CameraWriter.swift。

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <sys/mman.h>
#import <fcntl.h>
#import <unistd.h>
#import <dlfcn.h>

#define AXSIM_HEADER 64

typedef struct {
    uint32_t magic, width, height, active;
    uint64_t seq;
    uint32_t latest;
} AXSimHeader;

static void *gMap = NULL;
static size_t gMapSize = 0;

static AXSimHeader *AXSimMap(void) {
    if (gMap) return (AXSimHeader *)gMap;
    const char *udid = getenv("SIMULATOR_UDID");
    if (!udid) return NULL;
    NSString *path = [NSString stringWithFormat:@"/tmp/wis-motion/%s-camera.bin", udid];
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return NULL;
    off_t size = lseek(fd, 0, SEEK_END);
    if (size <= AXSIM_HEADER) { close(fd); return NULL; }
    void *map = mmap(NULL, (size_t)size, PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return NULL;
    gMap = map; gMapSize = (size_t)size;
    return (AXSimHeader *)gMap;
}

static BOOL AXSimActive(void) {
    AXSimHeader *h = AXSimMap();
    return h != NULL && h->magic == 0x4D435841 && h->active != 0;
}

// MARK: 偽のデバイスと入力（AVCaptureDevice の代わり）
//
// 本物の AVCaptureDevice / AVCaptureDeviceInput のサブクラスにする。Swift のアプリは `[AVCaptureDevice]` の配列から
// 要素を取り出すときに型を確かめるので、ただの NSObject だと `devices.contains(where:)` などで落ちる。
// 本物の init は使えないので `class_createInstance` で作る。シミュレーターには本物のカメラが無く、中身（_internal）は空のまま。

@interface AXSimDevice : AVCaptureDevice
@end
@implementation AXSimDevice
- (AVCaptureDevicePosition)position { return AVCaptureDevicePositionBack; }
- (NSString *)uniqueID { return @"axsim.camera"; }
- (NSString *)localizedName { return @"AXSimulator Camera"; }
- (NSString *)modelID { return @"AXSimulator"; }
- (NSString *)manufacturer { return @"AXSimulator"; }
- (AVCaptureDeviceType)deviceType { return AVCaptureDeviceTypeBuiltInWideAngleCamera; }
- (BOOL)hasMediaType:(AVMediaType)type { return [type isEqualToString:AVMediaTypeVideo]; }
- (BOOL)isConnected { return YES; }
- (BOOL)isSuspended { return NO; }
- (BOOL)lockForConfiguration:(NSError **)error { return YES; }
- (void)unlockForConfiguration {}
- (BOOL)supportsAVCaptureSessionPreset:(AVCaptureSessionPreset)preset { return YES; }
- (NSArray<AVCaptureDeviceFormat *> *)formats { return @[]; }
- (AVCaptureDeviceFormat *)activeFormat { return nil; }
@end

@interface AXSimInput : AVCaptureDeviceInput
- (void)setFakeDevice:(AXSimDevice *)device;
@end
@implementation AXSimInput {
    AXSimDevice *_fakeDevice;
}
- (void)setFakeDevice:(AXSimDevice *)device { _fakeDevice = device; }
- (AVCaptureDevice *)device { return _fakeDevice; }
- (NSArray<AVCaptureInputPort *> *)ports { return @[]; }
@end

static AXSimDevice *AXSimSharedDevice(void) {
    static AXSimDevice *device;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ device = (AXSimDevice *)class_createInstance([AXSimDevice class], 0); });
    return device;
}

static AXSimInput *AXSimMakeInput(AXSimDevice *device) {
    AXSimInput *input = (AXSimInput *)class_createInstance([AXSimInput class], 0);
    [input setFakeDevice:device];
    return input;
}

/// 出力と入力のあいだの接続。本物のセッションにつながないので、出力の `connection(with:)` は nil になり、
/// アプリはそこで失敗する。代わりに、いつも有効で、向きと反転を受けるだけの接続を返す。
@interface AXSimConnection : AVCaptureConnection
@end
@implementation AXSimConnection {
    CGFloat _angle;
    BOOL _mirrored;
    NSInteger _orientation;
}
- (BOOL)isEnabled { return YES; }
- (void)setEnabled:(BOOL)enabled {}
- (BOOL)isActive { return YES; }
- (NSArray *)inputPorts { return @[]; }
- (AVCaptureDevice *)sourceDevice { return AXSimSharedDevice(); }
- (BOOL)isVideoRotationAngleSupported:(CGFloat)angle { return YES; }
- (CGFloat)videoRotationAngle { return _angle; }
- (void)setVideoRotationAngle:(CGFloat)angle { _angle = angle; }
- (BOOL)isVideoMirroringSupported { return YES; }
- (BOOL)isVideoMirrored { return _mirrored; }
- (void)setVideoMirrored:(BOOL)mirrored { _mirrored = mirrored; }
- (BOOL)automaticallyAdjustsVideoMirroring { return NO; }
- (void)setAutomaticallyAdjustsVideoMirroring:(BOOL)adjusts {}
- (BOOL)isVideoOrientationSupported { return YES; }
- (NSInteger)videoOrientation { return _orientation ?: 1; }
- (void)setVideoOrientation:(NSInteger)orientation { _orientation = orientation; }
- (BOOL)isVideoStabilizationSupported { return NO; }
- (NSInteger)preferredVideoStabilizationMode { return 0; }
- (void)setPreferredVideoStabilizationMode:(NSInteger)mode {}
- (NSInteger)activeVideoStabilizationMode { return 0; }
@end

static const void *kConnectionKey = &kConnectionKey;
static const void *kMetadataTypesKey = &kMetadataTypesKey;
static const void *kVideoSettingsKey = &kVideoSettingsKey;

static AXSimConnection *AXSimConnectionFor(id output) {
    AXSimConnection *connection = objc_getAssociatedObject(output, kConnectionKey);
    if (!connection) {
        connection = (AXSimConnection *)class_createInstance([AXSimConnection class], 0);
        objc_setAssociatedObject(output, kConnectionKey, connection, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return connection;
}

// MARK: 映像を CMSampleBuffer にする

static CMSampleBufferRef AXSimCopyFrame(void) {
    AXSimHeader *h = AXSimMap();
    if (!h || h->magic != 0x4D435841 || h->width == 0 || h->height == 0) return NULL;
    size_t width = h->width, height = h->height, frameBytes = width * height * 4;
    const uint8_t *source = (const uint8_t *)gMap + AXSIM_HEADER + (size_t)(h->latest & 1) * frameBytes;
    if (AXSIM_HEADER + 2 * frameBytes > gMapSize) return NULL;

    CVPixelBufferRef pixels = NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes, &pixels) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(pixels, 0);
    uint8_t *destination = CVPixelBufferGetBaseAddress(pixels);
    size_t stride = CVPixelBufferGetBytesPerRow(pixels);
    for (size_t row = 0; row < height; row++) memcpy(destination + row * stride, source + row * width * 4, width * 4);
    CVPixelBufferUnlockBaseAddress(pixels, 0);

    CMVideoFormatDescriptionRef format = NULL;
    CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixels, &format);
    CMSampleTimingInfo timing = { CMTimeMake(1, 30), CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid };
    CMSampleBufferRef sample = NULL;
    CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pixels, format, &timing, &sample);
    if (format) CFRelease(format);
    CVPixelBufferRelease(pixels);
    return sample;
}

// MARK: セッションごとの状態

static const void *kRunningKey = &kRunningKey;
static const void *kFakeInputKey = &kFakeInputKey;
static const void *kOutputsKey = &kOutputsKey;
static const void *kDisplayKey = &kDisplayKey;
static const void *kLayerSessionKey = &kLayerSessionKey;

static NSHashTable *gSessions;   // 動いているセッション（弱参照）
static NSHashTable *gLayers;     // プレビューのレイヤー（弱参照）
static dispatch_source_t gTimer;

static void AXSimDeliver(void);

static void AXSimStartPump(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(gTimer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 30, NSEC_PER_SEC / 120);
        dispatch_source_set_event_handler(gTimer, ^{ AXSimDeliver(); });
        dispatch_resume(gTimer);
    });
}

static void AXSimDeliver(void) {
    if (!AXSimActive()) return;
    NSArray *sessions = gSessions.allObjects;
    if (sessions.count == 0) return;
    CMSampleBufferRef sample = AXSimCopyFrame();
    if (!sample) return;

    for (AVCaptureSession *session in sessions) {
        for (AVCaptureVideoDataOutput *output in (NSArray *)objc_getAssociatedObject(session, kOutputsKey)) {
            // 写真用・QR 用の出力も同じセッションに足される。映像のデータを受けるのは、映像用の出力だけ
            if (![output isKindOfClass:[AVCaptureVideoDataOutput class]]) continue;
            id<AVCaptureVideoDataOutputSampleBufferDelegate> delegate = output.sampleBufferDelegate;
            dispatch_queue_t queue = output.sampleBufferCallbackQueue;
            if (!delegate || !queue || ![delegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) continue;
            CFRetain(sample);
            dispatch_async(queue, ^{
                [delegate captureOutput:output didOutputSampleBuffer:sample fromConnection:nil];
                CFRelease(sample);
            });
        }
    }
    for (AVCaptureVideoPreviewLayer *layer in gLayers.allObjects) {
        AVCaptureSession *session = objc_getAssociatedObject(layer, kLayerSessionKey);
        if (![gSessions containsObject:session]) continue;
        AVSampleBufferDisplayLayer *display = objc_getAssociatedObject(layer, kDisplayKey);
        if (!display) {
            display = [AVSampleBufferDisplayLayer layer];
            objc_setAssociatedObject(layer, kDisplayKey, display, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [layer addSublayer:display];
        }
        display.frame = layer.bounds;
        display.videoGravity = layer.videoGravity;
        if (display.status == AVQueuedSampleBufferRenderingStatusFailed) [display flush];
        [display enqueueSampleBuffer:sample];
    }
    CFRelease(sample);
}

// MARK: 入れ替え

static void AXSimSwap(Class cls, SEL selector, id block, BOOL classMethod) {
    if (!cls) return;
    Class target = classMethod ? object_getClass(cls) : cls;
    Method method = class_getInstanceMethod(target, selector);
    if (!method) return;
    IMP replacement = imp_implementationWithBlock(block);
    method_setImplementation(method, replacement);
}

static IMP AXSimOriginal(Class cls, SEL selector, BOOL classMethod) {
    Class target = classMethod ? object_getClass(cls) : cls;
    Method method = class_getInstanceMethod(target, selector);
    return method ? method_getImplementation(method) : NULL;
}

static BOOL gInstalled = NO;

static void AXSimInstall(void) {
    if (gInstalled) return;
    Class deviceClass = NSClassFromString(@"AVCaptureDevice");
    Class sessionClass = NSClassFromString(@"AVCaptureSession");
    Class inputClass = NSClassFromString(@"AVCaptureDeviceInput");
    Class layerClass = NSClassFromString(@"AVCaptureVideoPreviewLayer");
    Class discoveryClass = NSClassFromString(@"AVCaptureDeviceDiscoverySession");
    NSLog(@"AXSIM install: device=%@ session=%@ input=%@ layer=%@", deviceClass, sessionClass, inputClass, layerClass);
    if (!deviceClass || !sessionClass || !inputClass || !layerClass) return;
    gInstalled = YES;
    gSessions = [NSHashTable weakObjectsHashTable];
    gLayers = [NSHashTable weakObjectsHashTable];

    // 許可は、いつも「許可済み」
    IMP originalStatus = AXSimOriginal(deviceClass, @selector(authorizationStatusForMediaType:), YES);
    AXSimSwap(deviceClass, @selector(authorizationStatusForMediaType:), ^NSInteger(id self, NSString *type) {
        NSLog(@"AXSIM authorizationStatus type=%@", type);
        if (AXSimActive() && [type isEqualToString:@"vide"]) return 3;
        return originalStatus ? ((NSInteger (*)(id, SEL, id))originalStatus)(self, @selector(authorizationStatusForMediaType:), type) : 0;
    }, YES);
    IMP originalRequest = AXSimOriginal(deviceClass, @selector(requestAccessForMediaType:completionHandler:), YES);
    AXSimSwap(deviceClass, @selector(requestAccessForMediaType:completionHandler:), ^(id self, NSString *type, void (^handler)(BOOL)) {
        NSLog(@"AXSIM requestAccess type=%@ active=%d", type, AXSimActive());
        if (AXSimActive() && [type isEqualToString:@"vide"]) {
            dispatch_async(dispatch_get_main_queue(), ^{ handler(YES); });
            return;
        }
        if (originalRequest) ((void (*)(id, SEL, id, id))originalRequest)(self, @selector(requestAccessForMediaType:completionHandler:), type, handler);
    }, YES);

    // デバイスの検出は、偽のデバイスを返す
    IMP originalDefault = AXSimOriginal(deviceClass, @selector(defaultDeviceWithMediaType:), YES);
    AXSimSwap(deviceClass, @selector(defaultDeviceWithMediaType:), ^id(id self, NSString *type) {
        if (AXSimActive() && [type isEqualToString:@"vide"]) return AXSimSharedDevice();
        return originalDefault ? ((id (*)(id, SEL, id))originalDefault)(self, @selector(defaultDeviceWithMediaType:), type) : nil;
    }, YES);
    IMP originalDefaultTyped = AXSimOriginal(deviceClass, @selector(defaultDeviceWithDeviceType:mediaType:position:), YES);
    AXSimSwap(deviceClass, @selector(defaultDeviceWithDeviceType:mediaType:position:), ^id(id self, id deviceType, NSString *type, NSInteger position) {
        if (AXSimActive() && [type isEqualToString:@"vide"]) return AXSimSharedDevice();
        return originalDefaultTyped ? ((id (*)(id, SEL, id, id, NSInteger))originalDefaultTyped)(self, @selector(defaultDeviceWithDeviceType:mediaType:position:), deviceType, type, position) : nil;
    }, YES);
    IMP originalDevices = AXSimOriginal(deviceClass, @selector(devicesWithMediaType:), YES);
    AXSimSwap(deviceClass, @selector(devicesWithMediaType:), ^NSArray *(id self, NSString *type) {
        if (AXSimActive() && [type isEqualToString:@"vide"]) return @[AXSimSharedDevice()];
        return originalDevices ? ((NSArray *(*)(id, SEL, id))originalDevices)(self, @selector(devicesWithMediaType:), type) : @[];
    }, YES);
    if (discoveryClass) {
        IMP originalDiscovery = AXSimOriginal(discoveryClass, @selector(devices), NO);
        AXSimSwap(discoveryClass, @selector(devices), ^NSArray *(id self) {
            if (AXSimActive()) return @[AXSimSharedDevice()];
            return originalDiscovery ? ((NSArray *(*)(id, SEL))originalDiscovery)(self, @selector(devices)) : @[];
        }, NO);
    }

    // 入力
    IMP originalInit = AXSimOriginal(inputClass, @selector(initWithDevice:error:), NO);
    AXSimSwap(inputClass, @selector(initWithDevice:error:), ^id(id self, id device, NSError **error) {
        if ([device isKindOfClass:[AXSimDevice class]]) {
            AXSimInput *input = AXSimMakeInput(device);
            // init は所有権つきで返す決まり。ブロックは ARC で所有権なしに返すので、1 回余分に retain する。
            // これが無いと呼び出し側が余分に release し、あとで偽の入力が解放済みになって落ちる。
            CFRetain((__bridge CFTypeRef)input);
            return input;
        }
        return originalInit ? ((id (*)(id, SEL, id, NSError **))originalInit)(self, @selector(initWithDevice:error:), device, error) : nil;
    }, NO);
    IMP originalFactory = AXSimOriginal(inputClass, @selector(deviceInputWithDevice:error:), YES);
    AXSimSwap(inputClass, @selector(deviceInputWithDevice:error:), ^id(id self, id device, NSError **error) {
        if ([device isKindOfClass:[AXSimDevice class]]) {
            return AXSimMakeInput(device);
        }
        return originalFactory ? ((id (*)(id, SEL, id, NSError **))originalFactory)(self, @selector(deviceInputWithDevice:error:), device, error) : nil;
    }, YES);

    // セッション
    IMP originalCanAddInput = AXSimOriginal(sessionClass, @selector(canAddInput:), NO);
    AXSimSwap(sessionClass, @selector(canAddInput:), ^BOOL(id self, id input) {
        if ([input isKindOfClass:[AXSimInput class]]) return YES;
        return originalCanAddInput ? ((BOOL (*)(id, SEL, id))originalCanAddInput)(self, @selector(canAddInput:), input) : NO;
    }, NO);
    IMP originalAddInput = AXSimOriginal(sessionClass, @selector(addInput:), NO);
    AXSimSwap(sessionClass, @selector(addInput:), ^(id self, id input) {
        if ([input isKindOfClass:[AXSimInput class]]) {
            objc_setAssociatedObject(self, kFakeInputKey, input, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        if (originalAddInput) ((void (*)(id, SEL, id))originalAddInput)(self, @selector(addInput:), input);
    }, NO);
    IMP originalRemoveInput = AXSimOriginal(sessionClass, @selector(removeInput:), NO);
    AXSimSwap(sessionClass, @selector(removeInput:), ^(id self, id input) {
        if ([input isKindOfClass:[AXSimInput class]]) {
            objc_setAssociatedObject(self, kFakeInputKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        if (originalRemoveInput) ((void (*)(id, SEL, id))originalRemoveInput)(self, @selector(removeInput:), input);
    }, NO);
    IMP originalInputs = AXSimOriginal(sessionClass, @selector(inputs), NO);
    AXSimSwap(sessionClass, @selector(inputs), ^NSArray *(id self) {
        NSArray *real = originalInputs ? ((NSArray *(*)(id, SEL))originalInputs)(self, @selector(inputs)) : @[];
        id fake = objc_getAssociatedObject(self, kFakeInputKey);
        return fake ? [real arrayByAddingObject:fake] : real;
    }, NO);

    IMP originalAddOutput = AXSimOriginal(sessionClass, @selector(addOutput:), NO);
    AXSimSwap(sessionClass, @selector(addOutput:), ^(id self, id output) {
        // 偽の入力があるセッションでは、本物の出力を足さない（本物のカメラの許可を求めてしまう）
        if (originalAddOutput && !objc_getAssociatedObject(self, kFakeInputKey)) {
            @try { ((void (*)(id, SEL, id))originalAddOutput)(self, @selector(addOutput:), output); } @catch (NSException *e) {}
        }
        NSMutableArray *outputs = objc_getAssociatedObject(self, kOutputsKey);
        if (!outputs) { outputs = [NSMutableArray array]; objc_setAssociatedObject(self, kOutputsKey, outputs, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        if (![outputs containsObject:output]) [outputs addObject:output];
    }, NO);
    IMP originalCanAddOutput = AXSimOriginal(sessionClass, @selector(canAddOutput:), NO);
    AXSimSwap(sessionClass, @selector(canAddOutput:), ^BOOL(id self, id output) {
        if (objc_getAssociatedObject(self, kFakeInputKey)) return YES;
        return originalCanAddOutput ? ((BOOL (*)(id, SEL, id))originalCanAddOutput)(self, @selector(canAddOutput:), output) : NO;
    }, NO);

    IMP originalStart = AXSimOriginal(sessionClass, @selector(startRunning), NO);
    AXSimSwap(sessionClass, @selector(startRunning), ^(id self) {
        if (objc_getAssociatedObject(self, kFakeInputKey) && AXSimActive()) {
            objc_setAssociatedObject(self, kRunningKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dispatch_async(dispatch_get_main_queue(), ^{
                [gSessions addObject:self];
                AXSimStartPump();
                [[NSNotificationCenter defaultCenter] postNotificationName:AVCaptureSessionDidStartRunningNotification object:self];
            });
            return;
        }
        if (originalStart) ((void (*)(id, SEL))originalStart)(self, @selector(startRunning));
    }, NO);
    IMP originalStop = AXSimOriginal(sessionClass, @selector(stopRunning), NO);
    AXSimSwap(sessionClass, @selector(stopRunning), ^(id self) {
        if (objc_getAssociatedObject(self, kRunningKey)) {
            objc_setAssociatedObject(self, kRunningKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dispatch_async(dispatch_get_main_queue(), ^{
                [gSessions removeObject:self];
                [[NSNotificationCenter defaultCenter] postNotificationName:AVCaptureSessionDidStopRunningNotification object:self];
            });
            return;
        }
        if (originalStop) ((void (*)(id, SEL))originalStop)(self, @selector(stopRunning));
    }, NO);
    IMP originalIsRunning = AXSimOriginal(sessionClass, @selector(isRunning), NO);
    AXSimSwap(sessionClass, @selector(isRunning), ^BOOL(id self) {
        if (objc_getAssociatedObject(self, kRunningKey)) return YES;
        return originalIsRunning ? ((BOOL (*)(id, SEL))originalIsRunning)(self, @selector(isRunning)) : NO;
    }, NO);

    // プレビュー: セッションを覚えて、映像を重ねる
    IMP originalSetSession = AXSimOriginal(layerClass, @selector(setSession:), NO);
    AXSimSwap(layerClass, @selector(setSession:), ^(id self, id session) {
        objc_setAssociatedObject(self, kLayerSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gLayers addObject:self];
        // 映像は自分で描くので、本物のセッションにはつながない（本物のカメラの許可を求めてしまう）
        if (AXSimActive()) return;
        if (originalSetSession) ((void (*)(id, SEL, id))originalSetSession)(self, @selector(setSession:), session);
    }, NO);
    IMP originalInitSession = AXSimOriginal(layerClass, @selector(initWithSession:), NO);
    AXSimSwap(layerClass, @selector(initWithSession:), ^id(id self, id session) {
        id layer = originalInitSession ? ((id (*)(id, SEL, id))originalInitSession)(self, @selector(initWithSession:), AXSimActive() ? nil : session) : nil;
        if (layer) {
            objc_setAssociatedObject(layer, kLayerSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gLayers addObject:layer];
        }
        return layer;
    }, NO);
    IMP originalInitNoConnection = AXSimOriginal(layerClass, @selector(initWithSessionWithNoConnection:), NO);
    AXSimSwap(layerClass, @selector(initWithSessionWithNoConnection:), ^id(id self, id session) {
        id layer = originalInitNoConnection ? ((id (*)(id, SEL, id))originalInitNoConnection)(self, @selector(initWithSessionWithNoConnection:), session) : nil;
        if (layer) {
            objc_setAssociatedObject(layer, kLayerSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gLayers addObject:layer];
        }
        return layer;
    }, NO);

    // 出力の接続: 本物のセッションにつないでいないので無い。映像を流している間は、偽の接続を返す
    Class outputClass = NSClassFromString(@"AVCaptureOutput");
    IMP originalConnectionWith = AXSimOriginal(outputClass, @selector(connectionWithMediaType:), NO);
    AXSimSwap(outputClass, @selector(connectionWithMediaType:), ^id(id self, id type) {
        id real = originalConnectionWith ? ((id (*)(id, SEL, id))originalConnectionWith)(self, @selector(connectionWithMediaType:), type) : nil;
        if (real || !AXSimActive()) return real;
        return AXSimConnectionFor(self);
    }, NO);
    IMP originalConnections = AXSimOriginal(outputClass, @selector(connections), NO);
    AXSimSwap(outputClass, @selector(connections), ^id(id self) {
        NSArray *real = originalConnections ? ((NSArray *(*)(id, SEL))originalConnections)(self, @selector(connections)) : @[];
        if (real.count > 0 || !AXSimActive()) return real;
        return @[AXSimConnectionFor(self)];
    }, NO);

    // 映像の設定: 本物の出力は、つながった入力のデバイスを見て設定を確かめるので、つながっていないと落ちる。映像を流している間は、覚えるだけにする
    Class dataOutputClass = NSClassFromString(@"AVCaptureVideoDataOutput");
    IMP originalSetVideoSettings = AXSimOriginal(dataOutputClass, @selector(setVideoSettings:), NO);
    AXSimSwap(dataOutputClass, @selector(setVideoSettings:), ^(id self, id settings) {
        objc_setAssociatedObject(self, kVideoSettingsKey, settings, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (AXSimActive()) return;
        if (originalSetVideoSettings) ((void (*)(id, SEL, id))originalSetVideoSettings)(self, @selector(setVideoSettings:), settings);
    }, NO);
    IMP originalGetVideoSettings = AXSimOriginal(dataOutputClass, @selector(videoSettings), NO);
    AXSimSwap(dataOutputClass, @selector(videoSettings), ^id(id self) {
        id stored = objc_getAssociatedObject(self, kVideoSettingsKey);
        if (stored && AXSimActive()) return stored;
        return originalGetVideoSettings ? ((id (*)(id, SEL))originalGetVideoSettings)(self, @selector(videoSettings)) : nil;
    }, NO);

    // QR などの読み取り: 本物の出力は、つながっていないと使える種類が空になる。映像を流している間は、主な種類を使えるとして答える
    Class metadataClass = NSClassFromString(@"AVCaptureMetadataOutput");
    IMP originalAvailableTypes = AXSimOriginal(metadataClass, @selector(availableMetadataObjectTypes), NO);
    AXSimSwap(metadataClass, @selector(availableMetadataObjectTypes), ^id(id self) {
        if (AXSimActive()) return @[AVMetadataObjectTypeQRCode, AVMetadataObjectTypeEAN13Code, AVMetadataObjectTypeEAN8Code, AVMetadataObjectTypeCode128Code, AVMetadataObjectTypeCode39Code, AVMetadataObjectTypePDF417Code, AVMetadataObjectTypeAztecCode, AVMetadataObjectTypeDataMatrixCode];
        return originalAvailableTypes ? ((id (*)(id, SEL))originalAvailableTypes)(self, @selector(availableMetadataObjectTypes)) : @[];
    }, NO);
    IMP originalSetTypes = AXSimOriginal(metadataClass, @selector(setMetadataObjectTypes:), NO);
    AXSimSwap(metadataClass, @selector(setMetadataObjectTypes:), ^(id self, id types) {
        objc_setAssociatedObject(self, kMetadataTypesKey, types, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (AXSimActive()) return;
        if (originalSetTypes) ((void (*)(id, SEL, id))originalSetTypes)(self, @selector(setMetadataObjectTypes:), types);
    }, NO);
    IMP originalGetTypes = AXSimOriginal(metadataClass, @selector(metadataObjectTypes), NO);
    AXSimSwap(metadataClass, @selector(metadataObjectTypes), ^id(id self) {
        id stored = objc_getAssociatedObject(self, kMetadataTypesKey);
        if (stored && AXSimActive()) return stored;
        return originalGetTypes ? ((id (*)(id, SEL))originalGetTypes)(self, @selector(metadataObjectTypes)) : @[];
    }, NO);

    // 画面の向き（iOS 17 以降）。偽のデバイスでは、縦向きの角度を答える
    Class rotationClass = NSClassFromString(@"AVCaptureDeviceRotationCoordinator");
    if (rotationClass) {
        Class fakeRotation = objc_allocateClassPair(rotationClass, "AXSimRotation", 0);
        if (fakeRotation) {
            SEL angleSelectors[] = { NSSelectorFromString(@"videoRotationAngleForHorizonLevelPreview"), NSSelectorFromString(@"videoRotationAngleForHorizonLevelCapture") };
            for (int index = 0; index < 2; index++) {
                class_addMethod(fakeRotation, angleSelectors[index], imp_implementationWithBlock(^CGFloat(id self) { return 90; }), "d@:");
            }
            objc_registerClassPair(fakeRotation);
            IMP originalRotationInit = AXSimOriginal(rotationClass, @selector(initWithDevice:previewLayer:), NO);
            AXSimSwap(rotationClass, @selector(initWithDevice:previewLayer:), ^id(id self, id device, id layer) {
                if ([device isKindOfClass:[AXSimDevice class]]) {
                    id rotation = class_createInstance(fakeRotation, 0);
                    CFRetain((__bridge CFTypeRef)rotation);
                    return rotation;
                }
                return originalRotationInit ? ((id (*)(id, SEL, id, id))originalRotationInit)(self, @selector(initWithDevice:previewLayer:), device, layer) : nil;
            }, NO);
        }
    }
}

static void AXSimImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (dladdr(header, &info) && info.dli_fname && strstr(info.dli_fname, "AVFoundation.framework/AVFoundation")) {
        NSLog(@"AXSIM AVFoundation image seen: %s", info.dli_fname);
        if (!gInstalled) AXSimInstall();
        if (!gInstalled) dispatch_async(dispatch_get_main_queue(), ^{ AXSimInstall(); });
    }
}

__attribute__((constructor)) static void AXSimCameraStart(void) {
    @autoreleasepool {
        NSString *bundlePath = NSBundle.mainBundle.bundlePath;
        NSString *identifier = NSBundle.mainBundle.bundleIdentifier ?: @"";
        if (![bundlePath hasSuffix:@".app"] || [identifier hasPrefix:@"com.apple."]) return;
        NSLog(@"AXSIM start in %@", bundlePath);
        // アプリが AVFoundation を最初から読んでいるときは、アプリのコードが動く前に入れ替えを済ませる
        AXSimInstall();
        _dyld_register_func_for_add_image(AXSimImageAdded);
    }
}
