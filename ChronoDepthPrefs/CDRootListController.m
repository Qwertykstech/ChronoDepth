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
static NSString *const kCDRescanNotify = @"com.chronodepth.prefs/RescanWallpaper";
static NSString *const kCDCustomWallpaperPath = @"/var/mobile/Library/Preferences/com.chronodepth.wallpaper.jpg";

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

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 136.0)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 12.0, width - 32.0, 112.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.layer.cornerRadius = 20.0;
    card.layer.masksToBounds = YES;

    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = card.bounds;
    gradient.colors = @[
        (__bridge id)[UIColor colorWithRed:0.08 green:0.12 blue:0.26 alpha:1.0].CGColor,
        (__bridge id)[UIColor colorWithRed:0.20 green:0.28 blue:0.60 alpha:1.0].CGColor,
        (__bridge id)[UIColor colorWithRed:0.55 green:0.18 blue:0.42 alpha:1.0].CGColor
    ];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    [card.layer insertSublayer:gradient atIndex:0];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 20.0, width - 72.0, 34.0)];
    titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    titleLabel.text = @"ChronoDepth 2.0";
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont systemFontOfSize:27.0 weight:UIFontWeightBold];

    UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 56.0, width - 72.0, 42.0)];
    subtitleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subtitleLabel.text = [self cd_localized:@"HEADER_SUBTITLE" fallback:@"Custom Lock Screen Clocks, Object Contour & Universal Depth"];
    subtitleLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.88];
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

- (void)_postDarwinNotification:(NSString *)name {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)name,
        NULL,
        NULL,
        YES
    );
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

    BOOL triggersRescan = ([key isEqualToString:@"depthSensitivity"] ||
                           [key isEqualToString:@"depthFeather"] ||
                           [key isEqualToString:@"useCustomWallpaperImage"]);
    [self _postDarwinNotification:(triggersRescan ? kCDRescanNotify : kCDReloadNotify)];
}

#pragma mark - Custom Actions

- (void)editCustomHexColor {
    CFPropertyListRef cfCur = CFPreferencesCopyAppValue(CFSTR("customHexColor"), (__bridge CFStringRef)kCDDomain);
    NSString *currentHex = cfCur ? CFBridgingRelease(cfCur) : @"#FFFFFF";

    NSString *title = [self cd_localized:@"HEX_ALERT_TITLE" fallback:@"Custom HEX Color"];
    NSString *msg = [self cd_localized:@"HEX_ALERT_MSG" fallback:@"Enter color in #RRGGBB format (e.g. #FFA8B8 or #00E5FF)."];
    NSString *cancel = [self cd_localized:@"CANCEL" fallback:@"Cancel"];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = currentHex;
        tf.placeholder = @"#FFFFFF";
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *entered = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (entered.length == 0) return;
        if (![entered hasPrefix:@"#"]) {
            entered = [@"#" stringByAppendingString:entered];
        }
        CFPreferencesSetAppValue(CFSTR("customHexColor"), (__bridge CFPropertyListRef)entered, (__bridge CFStringRef)kCDDomain);
        CFPreferencesSetAppValue(CFSTR("colorPreset"), (__bridge CFPropertyListRef)@(9), (__bridge CFStringRef)kCDDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCDDomain);
        [self _postDarwinNotification:kCDReloadNotify];
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)pickWallpaperPhoto {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!img) return;
        NSData *jpeg = UIImageJPEGRepresentation(img, 0.92);
        if (jpeg && [jpeg writeToFile:kCDCustomWallpaperPath atomically:YES]) {
            CFPreferencesSetAppValue(CFSTR("useCustomWallpaperImage"), kCFBooleanTrue, (__bridge CFStringRef)kCDDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kCDDomain);
            [self _postDarwinNotification:kCDRescanNotify];
            [self reloadSpecifiers];

            NSString *title = [self cd_localized:@"PHOTO_SAVED_TITLE" fallback:@"Photo Applied"];
            NSString *msg = [self cd_localized:@"PHOTO_SAVED_MSG" fallback:@"Wallpaper photo saved and sent to Depth & Contour engine."];
            UIAlertController *ok = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ok animated:YES completion:nil];
        }
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)rescanWallpaperNow {
    [self _postDarwinNotification:kCDRescanNotify];

    NSString *title = [self cd_localized:@"RESCAN_DONE_TITLE" fallback:@"Rescanning Wallpaper"];
    NSString *msg = [self cd_localized:@"RESCAN_DONE_MSG" fallback:@"Depth cutout and object contour are being updated right now."];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)respringAction {
    NSString *title = [self cd_localized:@"RESPRING_ALERT_TITLE" fallback:@"Respring?"];
    NSString *msg = [self cd_localized:@"RESPRING_ALERT_MSG" fallback:@"SpringBoard will restart to cleanly reload ChronoDepth."];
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
    const char *sbreloadPath = ROOT_PATH("/usr/bin/sbreload");
    if (access(sbreloadPath, X_OK) == 0) {
        const char *args[] = {"sbreload", NULL};
        posix_spawn(&pid, sbreloadPath, NULL, NULL, (char *const *)args, environ);
        return;
    }

    const char *killallPath = ROOT_PATH("/usr/bin/killall");
    if (access(killallPath, X_OK) == 0) {
        const char *sbArgs[] = {"killall", "-9", "backboardd", NULL};
        posix_spawn(&pid, killallPath, NULL, NULL, (char *const *)sbArgs, environ);
    }
}

- (void)resetPreferences {
    NSString *title = [self cd_localized:@"RESET_ALERT_TITLE" fallback:@"Reset Settings?"];
    NSString *msg = [self cd_localized:@"RESET_ALERT_MSG" fallback:@"All ChronoDepth clock styles, contour, and Depth Effect settings will return to defaults."];
    NSString *cancel = [self cd_localized:@"CANCEL" fallback:@"Cancel"];
    NSString *confirm = [self cd_localized:@"RESET_BUTTON" fallback:@"Reset"];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirm style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSArray<NSString *> *keys = @[
            @"enabled",
            @"clockStyle", @"materialStyle", @"fontWeight", @"clockHeight", @"clockScale",
            @"offsetX", @"offsetY", @"showDate", @"timeFormat",
            @"colorPreset", @"customHexColor", @"clockOpacity", @"shadowStrength",
            @"contourEnabled", @"contourStrength", @"contourGap",
            @"universalDepthEnabled", @"depthOpacity", @"depthSensitivity", @"depthFeather",
            @"layerPriority", @"useCustomWallpaperImage"
        ];
        for (NSString *k in keys) {
            CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kCDDomain);
        }
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCDDomain);
        [[NSFileManager defaultManager] removeItemAtPath:kCDCustomWallpaperPath error:nil];

        [self _postDarwinNotification:kCDRescanNotify];
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
