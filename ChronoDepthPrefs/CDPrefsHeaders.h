#import <UIKit/UIKit.h>

#if __has_include(<Preferences/PSViewController.h>)
#import <Preferences/PSViewController.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <Preferences/PSControlTableCell.h>
#import <Preferences/PSSliderTableCell.h>
#else

@interface PSSpecifier : NSObject
@property (nonatomic, retain) NSString *name;
@property (nonatomic, retain) NSString *identifier;
@property (nonatomic, assign) id target;
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (void)performSetterWithValue:(id)value;
- (id)performGetter;
@end

@interface PSViewController : UIViewController
@end

@interface PSListController : PSViewController <UITableViewDelegate, UITableViewDataSource> {
    NSArray *_specifiers;
}
@property (nonatomic, retain) UITableView *table;
- (NSArray *)specifiers;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (void)reloadSpecifiers;
@end

@interface PSTableCell : UITableViewCell
@property (nonatomic, retain) PSSpecifier *specifier;
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier;
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier;
@end

@interface PSControlTableCell : PSTableCell
@property (nonatomic, retain) UIControl *control;
- (UIControl *)newControl;
- (id)controlValue;
- (void)setValue:(id)value;
- (void)controlChanged:(UIControl *)control;
@end

@interface PSSliderTableCell : PSControlTableCell
@end

#endif
