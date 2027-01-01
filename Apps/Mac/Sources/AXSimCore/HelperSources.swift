enum HelperSources {
    /// アプリに DYLD_INSERT_LIBRARIES で入れるエージェント。アプリ自身の権限で Keychain と UserDefaults を読み、
    /// 通知 `dev.akidon0000.axsim.dump` を受けるたびにアプリの tmp へ JSON を書く。
    ///
    /// Keychain はアプリの entitlement（keychain-access-groups）が無いと読めず、entitlement 付きのプロセスは
    /// simctl spawn で動かせない。UserDefaults は外から plist を読めるが、書き出しが遅れるので今の値はこちらで読む。
    static let agent = #"""
    #import <Foundation/Foundation.h>
    #import <Security/Security.h>
    #import <UIKit/UIKit.h>
    #import <notify.h>
    #import <objc/message.h>

    static id AXSimEncode(id value) {
        if (value == nil || value == [NSNull null]) return @{@"type": @"null"};
        if ([value isKindOfClass:[NSString class]]) return @{@"type": @"string", @"value": value};
        if ([value isKindOfClass:[NSNumber class]]) {
            if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return @{@"type": @"bool", @"value": value};
            return @{@"type": @"number", @"value": value, @"integer": @(!CFNumberIsFloatType((__bridge CFNumberRef)value))};
        }
        if ([value isKindOfClass:[NSDate class]]) return @{@"type": @"date", @"value": @([(NSDate *)value timeIntervalSince1970])};
        if ([value isKindOfClass:[NSData class]]) return @{@"type": @"data", @"value": [(NSData *)value base64EncodedStringWithOptions:0]};
        if ([value isKindOfClass:[NSArray class]]) {
            NSMutableArray *items = [NSMutableArray array];
            for (id item in (NSArray *)value) [items addObject:AXSimEncode(item)];
            return @{@"type": @"array", @"value": items};
        }
        if ([value isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *items = [NSMutableDictionary dictionary];
            [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id item, BOOL *stop) {
                items[[key description]] = AXSimEncode(item);
            }];
            return @{@"type": @"dictionary", @"value": items};
        }
        // Realm の List や Set のように、配列ではないが列挙できるもの
        if ([value conformsToProtocol:@protocol(NSFastEnumeration)]) {
            NSMutableArray *items = [NSMutableArray array];
            for (id item in (id<NSFastEnumeration>)value) {
                if (items.count >= 200) break;
                [items addObject:AXSimEncode(item)];
            }
            return @{@"type": @"array", @"value": items};
        }
        return @{@"type": @"string", @"value": [value description]};
    }

    static NSArray *AXSimKeychainItems(void) {
        NSMutableArray *items = [NSMutableArray array];
        NSArray *classes = @[(id)kSecClassGenericPassword, (id)kSecClassInternetPassword, (id)kSecClassKey, (id)kSecClassCertificate, (id)kSecClassIdentity];
        for (id itemClass in classes) {
            NSDictionary *query = @{
                (id)kSecClass: itemClass,
                (id)kSecMatchLimit: (id)kSecMatchLimitAll,
                (id)kSecReturnAttributes: @YES,
                (id)kSecReturnData: @YES,
                (id)kSecAttrSynchronizable: (id)kSecAttrSynchronizableAny,
            };
            CFTypeRef result = NULL;
            OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
            if (status == errSecSuccess && result != NULL) {
                for (NSDictionary *item in (__bridge_transfer NSArray *)result) {
                    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
                    [item enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
                        if ([key isEqual:(id)kSecValueData] || [key isEqual:(id)kSecValueRef]) return;
                        attributes[[key description]] = AXSimEncode(value);
                    }];
                    NSData *data = item[(id)kSecValueData];
                    NSMutableDictionary *entry = [@{@"class": itemClass, @"attributes": attributes} mutableCopy];
                    if (data != nil) entry[@"data"] = AXSimEncode(data);
                    [items addObject:entry];
                }
            } else if (status != errSecItemNotFound) {
                [items addObject:@{@"class": itemClass, @"status": @(status)}];
            }
        }
        return items;
    }

    /// 今の画面の UIViewController を、根から見えているものまで順に並べる。
    static NSArray *AXSimViewControllers(void) {
        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) window = candidate;
            }
            if (window == nil) window = ((UIWindowScene *)scene).windows.firstObject;
        }
        NSMutableArray *chain = [NSMutableArray array];
        UIViewController *controller = window.rootViewController;
        while (controller != nil && chain.count < 20) {
            NSString *title = controller.title ?: controller.navigationItem.title ?: @"";
            [chain addObject:@{@"class": NSStringFromClass(controller.class), @"title": title}];
            UIViewController *next = controller.presentedViewController;
            if (next == nil && [controller isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)controller).visibleViewController;
            if (next == nil && [controller isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)controller).selectedViewController;
            if (next == nil && controller.childViewControllers.count == 1) next = controller.childViewControllers.firstObject;
            if (next == controller) break;
            controller = next;
        }
        return chain;
    }

    /// アプリが Realm を使っていれば、既定の Realm の中身を読む（クラスごとに 200 件まで）。
    static NSDictionary *AXSimRealm(void) {
        Class realmClass = NSClassFromString(@"RLMRealm");
        if (realmClass == nil) return nil;
        @try {
            id realm = [realmClass performSelector:NSSelectorFromString(@"defaultRealm")];
            NSMutableDictionary *classes = [NSMutableDictionary dictionary];
            for (id objectSchema in [[realm valueForKey:@"schema"] valueForKey:@"objectSchema"]) {
                NSString *className = [objectSchema valueForKey:@"className"];
                NSArray *properties = [[objectSchema valueForKey:@"properties"] valueForKey:@"name"];
                id results = [realm performSelector:NSSelectorFromString(@"allObjects:") withObject:className];
                // RLMResults の valueForKey: は各要素に効くので、count はメッセージで聞く
                NSUInteger count = ((NSUInteger (*)(id, SEL))objc_msgSend)(results, NSSelectorFromString(@"count"));
                NSMutableArray *rows = [NSMutableArray array];
                for (NSUInteger index = 0; index < MIN(count, 200); index++) {
                    id object = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(results, NSSelectorFromString(@"objectAtIndex:"), index);
                    NSMutableDictionary *row = [NSMutableDictionary dictionary];
                    for (NSString *property in properties) {
                        @try { row[property] = AXSimEncode([object valueForKey:property]); } @catch (NSException *e) {}
                    }
                    [rows addObject:@{@"type": @"dictionary", @"value": row}];
                }
                classes[className] = @{@"count": @(count), @"rows": rows};
            }
            NSString *path = [[[realm valueForKey:@"configuration"] valueForKey:@"fileURL"] path] ?: @"";
            return @{@"path": path, @"classes": classes};
        } @catch (NSException *exception) {
            return @{@"error": exception.reason ?: exception.name};
        }
    }

    static void AXSimDump(void) {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        NSDictionary *defaults = [[NSUserDefaults standardUserDefaults] persistentDomainForName:bundleID] ?: @{};
        NSDictionary *payload = @{
            @"bundleID": bundleID,
            @"dumpedAt": @([NSDate date].timeIntervalSince1970),
            @"keychain": AXSimKeychainItems(),
            @"defaults": AXSimEncode(defaults),
            @"viewControllers": AXSimViewControllers(),
            @"realm": AXSimRealm() ?: [NSNull null],
        };
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dev.akidon0000.axsim"];
        [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        [json writeToFile:[directory stringByAppendingPathComponent:@"dump.json"] atomically:YES];
    }

    __attribute__((constructor)) static void AXSimAgentStart(void) {
        static int token;
        notify_register_dispatch("dev.akidon0000.axsim.dump", &token, dispatch_get_main_queue(), ^(int t) {
            AXSimDump();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 2)), dispatch_get_main_queue(), ^{
            AXSimDump();
        });
    }
    """#

    /// アクセシビリティの設定を読み書きするコマンド。関数の名前は Swift 側（AccessibilitySetting）が渡す。
    ///   get <getter>...               各行に「getter=0|1」
    ///   set <getter> <setter> <0|1>   変えたあとの「getter=0|1」
    static let settingsTool = #"""
    #import <Foundation/Foundation.h>
    #include <dlfcn.h>

    static void *library;

    static int printValue(const char *getterName) {
        BOOL (*getter)(void) = dlsym(library, getterName);
        if (getter == NULL) {
            fprintf(stderr, "%s が見つからない\n", getterName);
            return 1;
        }
        printf("%s=%d\n", getterName, getter() ? 1 : 0);
        return 0;
    }

    int main(int argc, char **argv) {
        library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
        if (library == NULL || argc < 2) {
            fprintf(stderr, "usage: get <getter>... | set <getter> <setter> <0|1>\n");
            return 1;
        }
        if (strcmp(argv[1], "set") == 0 && argc == 5) {
            void (*setter)(BOOL) = dlsym(library, argv[3]);
            if (setter == NULL) {
                fprintf(stderr, "%s が見つからない\n", argv[3]);
                return 1;
            }
            setter(atoi(argv[4]) != 0);
            usleep(300000);
            return printValue(argv[2]);
        }
        int status = 0;
        for (int index = 2; index < argc; index++) {
            status |= printValue(argv[index]);
        }
        return status;
    }
    """#
}
