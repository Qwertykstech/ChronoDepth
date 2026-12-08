#import "CDRootListController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <spawn.h>
#import <unistd.h>

#if __has_include(<rootless.h>)
#import <rootless.h>
#else
#define ROOT_PATH(path) path
#define ROOT_PATH_NS(path) path
#endif

extern char **environ;

static NSString *const kCDDomain = @"com.chronodepth.prefs";
static NSString *const kCDReloadNotify = @"com.chronodepth.prefs/ReloadPrefs";

@implementation CDRootListController

- (NSBundle *)cd_bundle {
    return [NSBundle bundleForClass:[self class]];
}

- (NSString *)cd_localized:(NSString *)key fallback:(NSString *)fallback {
    NSString *val = [[self cd_bundle] localizedStringForKey:key value:fallback table:@"Root"];
    return val.length > 0 ? val : fallback;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    NSString *respringTitle = [self cd_localized:@"RESPRING_BUTTON" fallback:@"Respring"];
    UIBarButtonItem *respringItem = [[UIBarButtonItem alloc] initWithTitle:respringTitle
                                                                     style:UIBarButtonItemStylePlain
                                                                    target:self
                                                                    action:@selector(respringAction)];
    self.navigationItem.rightBarButtonItem = respringItem;

    [self cd_setupHeaderView];
}

- (void)cd_setupHeaderView {
    CGFloat width = CGRectGetWidth(self.view.bounds);
    if (width <= 0) width = 375.0;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 132.0)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 12.0, width - 32.0, 108.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.layer.cornerRadius = 18.0;
    card.layer.masksToBounds = YES;

    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = card.bounds;
    gradient.colors = @[
        (id)[UIColor colorWithRed:0.10 green:0.16 blue:0.32 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.22 green:0.34 blue:0.64 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.38 green:0.24 blue:0.56 alpha:1.0].CGColor
    ];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    [card.layer insertSublayer:gradient atIndex:0];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 22.0, width - 72.0, 34.0)];
    titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    titleLabel.text = @"ChronoDepth";
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont systemFontOfSize:28.0 weight:UIFontWeightBold];

    UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 58.0, width - 72.0, 36.0)];
    subtitleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subtitleLabel.text = [self cd_localized:@"HEADER_SUBTITLE" fallback:@"Lock Screen Clock Stretch & Depth Effect • v1.0.0"];
    subtitleLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.85];
    subtitleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    subtitleLabel.numberOfLines = 2;

    [card addSubview:titleLabel];
    [card addSubview:subtitleLabel];
    [header addSubview:card];

    self.table.tableHeaderView = header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.table.tableHeaderView;
    if (header && header.subviews.count > 0) {
        UIView *card = header.subviews.firstObject;
        for (CALayer *layer in card.layer.sublayers) {
            if ([layer isKindOfClass:[CAGradientLayer class]]) {
                layer.frame = card.bounds;
            }
        }
    }
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return [specifier propertyForKey:@"default"];

    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kCDDomain);
    if (value != NULL) {
        return CFBridgingRelease(value);
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;

    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)kCDDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kCDDomain);

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kCDReloadNotify,
        NULL,
        NULL,
        YES
    );
}

- (void)respringAction {
    NSString *title = [self cd_localized:@"RESPRING_ALERT_TITLE" fallback:@"Respring?"];
    NSString *msg = [self cd_localized:@"RESPRING_ALERT_MSG" fallback:@"SpringBoard and PosterBoard will restart to apply all Depth Effect changes."];
    NSString *cancel = [self cd_localized:@"CANCEL" fallback:@"Cancel"];
    NSString *confirm = [self cd_localized:@"RESPRING_BUTTON" fallback:@"Respring"];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirm style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self cd_performRespring];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)cd_performRespring {
    pid_t pid;

    // Restart PosterBoard first so PosterKit depth configuration reloads cleanly on iOS 16-17
    const char *killallPath = ROOT_PATH("/usr/bin/killall");
    if (access(killallPath, X_OK) == 0) {
        const char *pbArgs[] = {"killall", "-9", "PosterBoard", NULL};
        posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)pbArgs, environ);
    }

    const char *sbreloadPath = ROOT_PATH("/usr/bin/sbreload");
    if (access(sbreloadPath, X_OK) == 0) {
        const char *args[] = {"sbreload", NULL};
        posix_spawn(&pid, sbreloadPath, NULL, NULL, (char *const *)args, environ);
        return;
    }

    if (access(killallPath, X_OK) == 0) {
        const char *sbArgs[] = {"killall", "-9", "backboardd", NULL};
        posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)sbArgs, environ);
    }
}

- (void)resetPreferences {
    NSString *title = [self cd_localized:@"RESET_ALERT_TITLE" fallback:@"Reset Settings?"];
    NSString *msg = [self cd_localized:@"RESET_ALERT_MSG" fallback:@"All clock stretch and Depth Effect settings will return to defaults."];
    NSString *cancel = [self cd_localized:@"CANCEL" fallback:@"Cancel"];
    NSString *confirm = [self cd_localized:@"RESET_BUTTON" fallback:@"Reset"];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirm style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSArray<NSString *> *keys = @[
            @"enabled",
            @"heightScale", @"widthScale", @"uniformScale", @"stretchAnchor",
            @"offsetX", @"offsetY", @"rotationDegrees",
            @"autoPushWidgets", @"widgetOffsetY",
            @"depthMode", @"bypassDepthLimits", @"depthOpacity", @"layerPriority",
            @"clockOpacity", @"depthShadowEnabled", @"shadowOpacity", @"shadowRadius"
        ];
        for (NSString *k in keys) {
            CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kCDDomain);
        }
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCDDomain);

        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)kCDReloadNotify,
            NULL,
            NULL,
            YES
        );
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
