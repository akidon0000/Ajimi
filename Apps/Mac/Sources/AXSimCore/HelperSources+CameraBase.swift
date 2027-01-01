/// カメラの dylib のソースの前半（共有メモリ、偽のデバイスと入力、映像を配る処理）。
extension HelperSources {
    static let cameraAgentBase = #"""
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

    #define AXSIM_FILE "/tmp/dev.akidon0000.axsim/camera.bin"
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
        int fd = open(AXSIM_FILE, O_RDONLY);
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
    // 要素を取り出すときに型を確かめるので、ただの NSObject だと `devices.contains(where:)` などで落ちる（Sansan アプリで確認）。
    // 本物の init は使えないので `class_createInstance` で作る。シミュレーターには本物のカメラが無く、中身（_internal）は空のまま。

    @interface AXSimDevice : AVCaptureDevice
    @end
    @implementation AXSimDevice
    - (AVCaptureDevicePosition)position { return AVCaptureDevicePositionBack; }
    - (NSString *)uniqueID { return @"axsim.camera"; }
    - (NSString *)localizedName { return @"Ajimi Camera"; }
    - (NSString *)modelID { return @"Ajimi"; }
    - (NSString *)manufacturer { return @"Ajimi"; }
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
    /// アプリはそこで失敗する（Sansan の `VideoCapture`）。代わりに、いつも有効で、向きと反転を受けるだけの接続を返す。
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

    // アプリがカメラを使っている目印。セッションが動いている間、時刻を書く（Ajimi が Mac のカメラを動かす・止めるのに使う）
    static void *gUseMap = NULL;
    static void AXSimBeat(void) {
        if (!gUseMap) {
            int descriptor = open("/tmp/dev.akidon0000.axsim/camera-use.bin", O_RDWR | O_CREAT, 0666);
            if (descriptor < 0) return;
            ftruncate(descriptor, 64);
            void *map = mmap(NULL, 64, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0);
            close(descriptor);
            if (map == MAP_FAILED) return;
            gUseMap = map;
        }
        *(volatile uint64_t *)gUseMap = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    }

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
        AXSimBeat();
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
    """#
}
