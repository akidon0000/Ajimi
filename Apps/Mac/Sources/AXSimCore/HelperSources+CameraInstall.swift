/// カメラの dylib のソースの後半（AVFoundation の入れ替え）と、全体をつなげたもの。
extension HelperSources {
    /// シミュレーターの中のアプリに、カメラを付ける dylib。`launchctl setenv DYLD_INSERT_LIBRARIES` で、これから起動するアプリ全部に入る。
    /// Ajimi が共有メモリ（/tmp/dev.akidon0000.axsim/camera.bin）へ書いた映像を、AVCaptureSession の映像として流す。
    /// アプリ（.app）で、com.apple. 以外のものだけに働く。共有メモリの `active` が 0 の間は、元のカメラの動きのまま。
    static var cameraAgent: String {
        cameraAgentBase + cameraAgentInstall
    }

    static let cameraAgentInstall = #"""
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
                AXSimBeat();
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
    """#
}
