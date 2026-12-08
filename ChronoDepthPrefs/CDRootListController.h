#import "CDPrefsHeaders.h"

@interface CDRootListController : PSListController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
- (void)respringAction;
- (void)resetPreferences;
- (void)pickWallpaperPhoto;
- (void)rescanWallpaperNow;
- (void)editCustomHexColor;
@end
