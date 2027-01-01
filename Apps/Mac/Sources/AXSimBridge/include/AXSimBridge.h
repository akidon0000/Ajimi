// Apple の非公開フレームワーク（CoreSimulator、AccessibilityPlatformTranslation）への薄い橋渡し。
// フレームワークはリンクせず、実行時に dlopen で読み込む。Xcode の場所が変わっても動くようにするため。
// Swift 側からは AXSimCore 経由で使う。ここでは Objective-C のランタイムを直接叩く処理だけを書く。

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const AXSBErrorDomain;

typedef NS_ERROR_ENUM(AXSBErrorDomain, AXSBErrorCode) {
    AXSBErrorFrameworkMissing = 1,
    AXSBErrorDeviceNotFound = 2,
    AXSBErrorDeviceNotBooted = 3,
    AXSBErrorNoFrontmostApplication = 4,
    AXSBErrorElementNotFound = 5,
    AXSBErrorFramebufferUnavailable = 6,
};

/// シミュレーター 1 台。CoreSimulator の SimDevice を包む。
@interface AXSBDevice : NSObject
@property (nonatomic, readonly) NSString *udid;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSString *stateString;
@property (nonatomic, readonly) NSString *runtimeName;
@property (nonatomic, readonly) NSString *runtimeIdentifier;
@property (nonatomic, readonly) NSString *deviceTypeName;
@property (nonatomic, readonly) NSString *dataPath;
@property (nonatomic, readonly) BOOL isBooted;
@property (nonatomic, readonly) BOOL isAvailable;
/// 最後に起動した時刻。起動の直後かどうかの判断に使う。
@property (nonatomic, readonly, nullable) NSDate *lastBootedAt;
- (instancetype)init NS_UNAVAILABLE;
@end

/// CoreSimulator のサービス。デバイスの一覧と取得を受け持つ。
@interface AXSBSimulatorService : NSObject
/// `developerDir` は `xcode-select -p` の値（…/Contents/Developer）。
+ (nullable AXSBSimulatorService *)serviceWithDeveloperDir:(NSString *)developerDir error:(NSError **)error;
- (NSArray<AXSBDevice *> *)devices;
- (nullable AXSBDevice *)deviceWithUDID:(NSString *)udid;
- (instancetype)init NS_UNAVAILABLE;
@end

/// 画面の IOSurface を追いかける。更新のたびに `frameHandler` を呼ぶ（呼ばれるキューは決まっていない）。
@interface AXSBFramebuffer : NSObject
- (nullable instancetype)initWithDevice:(AXSBDevice *)device error:(NSError **)error;
/// 画面が複数ある端末では、`pointSize`（アクセシビリティのツリーの画面の大きさ）と形が合う画面を選ぶ。
- (nullable instancetype)initWithDevice:(AXSBDevice *)device pointSize:(CGSize)pointSize error:(NSError **)error;
/// 今の画面。端末の画素単位。回転やサイズ変更で入れ替わる。
@property (nonatomic, readonly, nullable) IOSurfaceRef surface;
@property (nonatomic, copy, nullable) void (^frameHandler)(void);
- (void)start;
- (void)stop;
/// 今の画面を CGImage にする（呼び出し側で解放する）。
- (nullable CGImageRef)copyImage CF_RETURNS_RETAINED;
- (instancetype)init NS_UNAVAILABLE;
@end

/// アクセシビリティツリーの取得と操作。iOS 側の要素を AXPTranslator で mac の要素に翻訳して読む。
/// すべての呼び出しは内部の直列キューで順に処理する（AXPTranslator が共有の 1 個しかないため）。
@interface AXSBAccessibilityClient : NSObject
- (instancetype)initWithDevice:(AXSBDevice *)device;
/// 最前面のアプリのツリーを辞書で返す。キーは AXSimCore の AXNodeDecoder を参照。
- (nullable NSDictionary<NSString *, id> *)snapshotWithMaxDepth:(NSInteger)maxDepth error:(NSError **)error;
/// 座標（端末のポイント単位）にある要素の ID。直前の snapshot に無い要素でも操作できるように覚えておく。
- (nullable NSDictionary<NSString *, id> *)elementAtPoint:(CGPoint)point error:(NSError **)error;
/// AXPress、AXCancel、AXScrollToVisible、AXIncrement などのアクションを実行する。
- (BOOL)performAction:(NSString *)action onElement:(NSString *)elementID error:(NSError **)error;
/// テキスト欄などの値を書き換える。
- (BOOL)setValue:(NSString *)value onElement:(NSString *)elementID error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;
@end

/// シミュレーターの中の dtuhidd（CoreDevice の HID の受け口）へ、タッチとハードウェアのボタンを送る。
/// Xcode 27 の CoreSimulator では、従来の Indigo HID の経路は閉じていて、こちらだけが届く（ax-simulator の ADR 0013）。
@interface AXSBHIDClient : NSObject
- (nullable instancetype)initWithDevice:(AXSBDevice *)device error:(NSError **)error;
/// 指とボタンの口へ先につなぎ、dtuhidd がセッションを始めるまで待つ（1.5〜13 秒ほど。最長 15 秒）。メインスレッドから呼ばない。
/// つないでいないまま送ると、送信はつないで準備ができるまで待たされる（呼び出し側はすぐ戻る）。
- (BOOL)prepareWithError:(NSError **)error;
/// 指の口だけ、ボタンの口だけ、キーボードの口だけを先につなぎ、準備ができるまで待つ。メインスレッドから呼ばない。
- (BOOL)prepareTouchWithError:(NSError **)error;
- (BOOL)prepareButtonsWithError:(NSError **)error;
- (BOOL)prepareKeyboardWithError:(NSError **)error;
/// それまでに積んだメッセージを送り終えるまで待つ。
- (void)waitUntilSent;
/// 送信は内部のキューに積んで順に送るので、呼び出し側は止まらない。
/// 指の位置は画面に対する 0〜1 の割合。`eventType` は 0 = 触れる、1 = 動かす、2 = 離す。
/// `hasPointTwo` が YES なら 2 本目の指も送る。`edge` は画面の端からのジェスチャー（0 = なし）。`screenID` は触る画面の番号（1 = 主画面）。
- (BOOL)sendTouchPointOne:(CGPoint)pointOne pointTwo:(CGPoint)pointTwo hasPointTwo:(BOOL)hasPointTwo eventType:(uint64_t)eventType edge:(uint64_t)edge screenID:(uint64_t)screenID error:(NSError **)error;
/// HID の usage page と usage code のボタン。`down` が YES で押す、NO で離す。
- (BOOL)sendButtonUsagePage:(uint64_t)usagePage usageCode:(uint64_t)usageCode down:(BOOL)down error:(NSError **)error;
/// キーボードのキー（HID の keyboard page 0x07 の usage code）。`down` が YES で押す、NO で離す。
- (BOOL)sendKeyboardUsage:(uint64_t)usageCode down:(BOOL)down error:(NSError **)error;
/// 折りたためる端末の開き具合（0 = 閉じる、180 = 開ききる）。Device Hub の開閉のスライダーと同じものを送る。
- (BOOL)sendHingeAngle:(double)degrees error:(NSError **)error;
- (void)invalidate;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
