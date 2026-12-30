// アプリに差し込む dylib。CMMotionManager の答えを、共有ファイルに書かれた動きに差し替える（試作）。
// アプリのコードは変えない。起動するとき DYLD_INSERT_LIBRARIES で入れる。
//
// 共有ファイルは /tmp/wis-motion/<端末の UDID>.bin。書くのは motion.ts。並びは struct WISFrame のとおり。

#import <CoreMotion/CoreMotion.h>
#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <objc/runtime.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <unistd.h>

typedef struct {
    uint32_t magic;   // 'WISM'
    uint32_t active;
    uint64_t seqHead; // seqTail と同じなら、書いている途中ではない
    double gravity[3];
    double user[3];
    double rate[3];
    double quaternion[4]; // x, y, z, w。端末 → 基準の向き
    uint64_t seqTail;
} WISFrame;

static const uint32_t kMagic = 0x4D534957;

static BOOL WISRead(WISFrame *out) {
    static WISFrame *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *udid = getenv("SIMULATOR_UDID");
        if (!udid) return;
        NSString *path = [NSString stringWithFormat:@"/tmp/wis-motion/%s.bin", udid];
        int fd = open(path.fileSystemRepresentation, O_RDONLY);
        if (fd < 0) return;
        struct stat info;
        if (fstat(fd, &info) == 0 && info.st_size >= (off_t)sizeof(WISFrame)) {
            void *address = mmap(NULL, sizeof(WISFrame), PROT_READ, MAP_SHARED, fd, 0);
            if (address != MAP_FAILED) map = address;
        }
        close(fd);
    });
    if (!map) return NO;
    for (int attempt = 0; attempt < 8; attempt++) {
        uint64_t tail = __atomic_load_n(&map->seqTail, __ATOMIC_ACQUIRE);
        memcpy(out, map, sizeof(WISFrame));
        __atomic_thread_fence(__ATOMIC_ACQUIRE);
        if (__atomic_load_n(&map->seqHead, __ATOMIC_ACQUIRE) == tail && out->seqHead == tail && out->seqTail == tail) {
            return out->magic == kMagic && out->active;
        }
    }
    return NO;
}

/// アプリがセンサーを使い始めたことを、サーバーに知らせる。再生は、これを待ってから始める
static void WISAnnounceStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSString stringWithFormat:@"/tmp/wis-motion/%s.started", getenv("SIMULATOR_UDID")];
        close(open(path.fileSystemRepresentation, O_WRONLY | O_CREAT, 0600));
    });
}

#pragma mark - 渡す値

// どれも本物のサブクラスにする。Swift から渡したときに型の確認で落ちないようにするため。

@interface WISAttitude : CMAttitude
@end
@implementation WISAttitude {
    CMQuaternion _q;
}
+ (instancetype)with:(CMQuaternion)q {
    WISAttitude *attitude = class_createInstance(self, 0);
    attitude->_q = q;
    return attitude;
}
- (CMQuaternion)quaternion { return _q; }
- (CMRotationMatrix)rotationMatrix {
    // CoreMotion の行列は、基準の向きから端末への変換（重力 = 行列 × (0, 0, -1)）
    double x = _q.x, y = _q.y, z = _q.z, w = _q.w;
    CMRotationMatrix m;
    m.m11 = 1 - 2 * (y * y + z * z); m.m12 = 2 * (x * y + z * w);     m.m13 = 2 * (x * z - y * w);
    m.m21 = 2 * (x * y - z * w);     m.m22 = 1 - 2 * (x * x + z * z); m.m23 = 2 * (y * z + x * w);
    m.m31 = 2 * (x * z + y * w);     m.m32 = 2 * (y * z - x * w);     m.m33 = 1 - 2 * (x * x + y * y);
    return m;
}
- (double)pitch { return asin(fmax(-1, fmin(1, self.rotationMatrix.m23))); }
- (double)roll { CMRotationMatrix m = self.rotationMatrix; return atan2(-m.m13, m.m33); }
- (double)yaw { CMRotationMatrix m = self.rotationMatrix; return atan2(-m.m21, m.m22); }
- (void)multiplyByInverseOfAttitude:(CMAttitude *)reference {
    CMQuaternion a = reference.quaternion, b = _q;
    a.x = -a.x; a.y = -a.y; a.z = -a.z;
    _q = (CMQuaternion){
        .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    };
}
- (id)copyWithZone:(NSZone *)zone { return [WISAttitude with:_q]; }
@end

#define WIS_LOG_ITEM(NAME, BASE)                                              \
    @interface NAME : BASE                                                    \
    @end                                                                      \
    @implementation NAME {                                                    \
        WISFrame _frame;                                                      \
        NSTimeInterval _time;                                                 \
    }                                                                         \
    +(instancetype)with : (WISFrame)frame at : (NSTimeInterval)time {         \
        NAME *item = class_createInstance(self, 0);                           \
        item->_frame = frame;                                                 \
        item->_time = time;                                                   \
        return item;                                                          \
    }                                                                         \
    -(NSTimeInterval)timestamp { return _time; }                              \
    -(id)copyWithZone : (NSZone *)zone { return self; }

WIS_LOG_ITEM(WISAccelerometerData, CMAccelerometerData)
- (CMAcceleration)acceleration {
    return (CMAcceleration){ _frame.gravity[0] + _frame.user[0], _frame.gravity[1] + _frame.user[1], _frame.gravity[2] + _frame.user[2] };
}
@end

WIS_LOG_ITEM(WISGyroData, CMGyroData)
- (CMRotationRate)rotationRate { return (CMRotationRate){ _frame.rate[0], _frame.rate[1], _frame.rate[2] }; }
@end

WIS_LOG_ITEM(WISDeviceMotion, CMDeviceMotion)
- (CMAttitude *)attitude {
    return [WISAttitude with:(CMQuaternion){ _frame.quaternion[0], _frame.quaternion[1], _frame.quaternion[2], _frame.quaternion[3] }];
}
- (CMRotationRate)rotationRate { return (CMRotationRate){ _frame.rate[0], _frame.rate[1], _frame.rate[2] }; }
- (CMAcceleration)gravity { return (CMAcceleration){ _frame.gravity[0], _frame.gravity[1], _frame.gravity[2] }; }
- (CMAcceleration)userAcceleration { return (CMAcceleration){ _frame.user[0], _frame.user[1], _frame.user[2] }; }
- (CMCalibratedMagneticField)magneticField { return (CMCalibratedMagneticField){ .accuracy = CMMagneticFieldCalibrationAccuracyUncalibrated }; }
- (double)heading { return -1; }
- (CMDeviceMotionSensorLocation)sensorLocation { return CMDeviceMotionSensorLocationDefault; }
@end

#pragma mark - 更新

typedef id (^WISMake)(WISFrame frame, NSTimeInterval time);

/// 加速度、ジャイロ、デバイスモーションのそれぞれ 1 本。決まった間隔で、いちばん新しい値を渡す
@interface WISStream : NSObject
@property(nonatomic) NSTimeInterval interval;
@property(nonatomic, readonly) BOOL active;
@property(nonatomic, copy) WISMake make;
@end

@implementation WISStream {
    dispatch_source_t _timer;
    NSOperationQueue *_queue;
    void (^_handler)(id, NSError *);
    BOOL _active;
}
- (BOOL)active { @synchronized(self) { return _active; } }
- (id)latest {
    WISFrame frame;
    return self.active && WISRead(&frame) ? self.make(frame, NSProcessInfo.processInfo.systemUptime) : nil;
}
- (void)startOn:(NSOperationQueue *)queue handler:(void (^)(id, NSError *))handler {
    @synchronized(self) {
        _active = YES;
        _queue = queue;
        _handler = [handler copy];
        [self schedule];
    }
    WISAnnounceStart();
}
- (void)stop {
    @synchronized(self) {
        _active = NO;
        _handler = nil;
        [self schedule];
    }
}
- (void)setInterval:(NSTimeInterval)interval {
    @synchronized(self) {
        _interval = interval;
        [self schedule];
    }
}
- (void)schedule {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    if (!_active || !_handler) return;
    // 本物の上限はおよそ 100 Hz。指定が無いときも同じにする
    uint64_t step = (uint64_t)(fmax(_interval, 0.01) * NSEC_PER_SEC);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, step), step, NSEC_PER_MSEC);
    NSOperationQueue *queue = _queue;
    void (^handler)(id, NSError *) = _handler;
    __weak WISStream *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{
        // 受け取る側が追いつかないときは、ためずに飛ばす
        if (queue.operationCount > 2) return;
        id item = [weakSelf latest];
        if (item) [queue addOperationWithBlock:^{ if (weakSelf.active) handler(item, nil); }];
    });
    dispatch_resume(_timer);
}
- (void)dealloc { if (_timer) dispatch_source_cancel(_timer); }
@end

static WISStream *WISStreamFor(id manager, const void *key, WISMake make) {
    @synchronized(manager) {
        WISStream *stream = objc_getAssociatedObject(manager, key);
        if (!stream) {
            stream = [WISStream new];
            stream.make = make;
            objc_setAssociatedObject(manager, key, stream, OBJC_ASSOCIATION_RETAIN);
        }
        return stream;
    }
}

static void WISReplace(NSString *name, id block) {
    Method method = class_getInstanceMethod(CMMotionManager.class, NSSelectorFromString(name));
    if (method) method_setImplementation(method, imp_implementationWithBlock(block));
}

/// 加速度などの 1 種類について、CMMotionManager のメソッドを全部差し替える
static void WISInstall(NSString *upper, NSString *lower, NSString *data, const void *key, WISMake make) {
    WISStream * (^stream)(id) = ^(id manager) { return WISStreamFor(manager, key, make); };
    WISReplace([NSString stringWithFormat:@"is%@Available", upper], ^BOOL(id self) { return YES; });
    WISReplace([NSString stringWithFormat:@"is%@Active", upper], ^BOOL(id self) { return stream(self).active; });
    WISReplace([lower stringByAppendingString:@"UpdateInterval"], ^NSTimeInterval(id self) { return stream(self).interval; });
    WISReplace([NSString stringWithFormat:@"set%@UpdateInterval:", upper], ^(id self, NSTimeInterval value) { stream(self).interval = value; });
    WISReplace(data, ^id(id self) { return [stream(self) latest]; });
    WISReplace([NSString stringWithFormat:@"start%@Updates", upper], ^(id self) { [stream(self) startOn:nil handler:nil]; });
    WISReplace([NSString stringWithFormat:@"start%@UpdatesToQueue:withHandler:", upper], ^(id self, NSOperationQueue *queue, id handler) {
        [stream(self) startOn:queue handler:handler];
    });
    WISReplace([NSString stringWithFormat:@"stop%@Updates", upper], ^(id self) { [stream(self) stop]; });
}

__attribute__((constructor)) static void WISMotionStart(void) {
    WISFrame frame;
    // 動きが届いていない端末では、何も差し替えない（いつもの Simulator のまま）
    if (!WISRead(&frame)) return;
    static char accelerometer, gyro, motion;
    WISInstall(@"Accelerometer", @"accelerometer", @"accelerometerData", &accelerometer, ^(WISFrame f, NSTimeInterval t) { return [WISAccelerometerData with:f at:t]; });
    WISInstall(@"Gyro", @"gyro", @"gyroData", &gyro, ^(WISFrame f, NSTimeInterval t) { return [WISGyroData with:f at:t]; });
    WISMake makeMotion = ^(WISFrame f, NSTimeInterval t) { return [WISDeviceMotion with:f at:t]; };
    WISInstall(@"DeviceMotion", @"deviceMotion", @"deviceMotion", &motion, makeMotion);
    WISReplace(@"startDeviceMotionUpdatesUsingReferenceFrame:", ^(id self, CMAttitudeReferenceFrame reference) {
        [WISStreamFor(self, &motion, makeMotion) startOn:nil handler:nil];
    });
    WISReplace(@"startDeviceMotionUpdatesUsingReferenceFrame:toQueue:withHandler:", ^(id self, CMAttitudeReferenceFrame reference, NSOperationQueue *queue, id handler) {
        [WISStreamFor(self, &motion, makeMotion) startOn:queue handler:handler];
    });
    NSLog(@"WISMotion: CMMotionManager を差し替えた");
}
