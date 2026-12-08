#import "CDSliderCell.h"

@interface CDSliderCell ()
@property (nonatomic, strong) UILabel *titleLabelCustom;
@property (nonatomic, strong) UIButton *valueButton;
@end

@implementation CDSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier
                    specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        self.titleLabelCustom = [[UILabel alloc] init];
        self.titleLabelCustom.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        self.titleLabelCustom.adjustsFontSizeToFitWidth = YES;
        self.titleLabelCustom.minimumScaleFactor = 0.8;
        [self.contentView addSubview:self.titleLabelCustom];

        self.valueButton = [UIButton buttonWithType:UIButtonTypeSystem];
        self.valueButton.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:14.0 weight:UIFontWeightSemibold];
        self.valueButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [self.valueButton addTarget:self action:@selector(cd_promptExactValue) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:self.valueButton];

        UISlider *slider = (UISlider *)self.control;
        if ([slider isKindOfClass:[UISlider class]]) {
            slider.continuous = YES;
            [slider addTarget:self action:@selector(cd_sliderDidChange:) forControlEvents:UIControlEventValueChanged];
            [slider addTarget:self action:@selector(cd_sliderDidFinish:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        }

        [self cd_updateLabelsFromSpecifier:specifier];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.textLabel.hidden = YES;
    self.detailTextLabel.hidden = YES;

    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat pad = 16.0;
    CGFloat valueW = 78.0;

    self.titleLabelCustom.frame = CGRectMake(pad, 10.0, MAX(40.0, w - pad * 2.0 - valueW - 8.0), 22.0);
    self.valueButton.frame = CGRectMake(w - pad - valueW, 7.0, valueW, 28.0);

    if ([self.control isKindOfClass:[UISlider class]]) {
        self.control.frame = CGRectMake(pad, 38.0, MAX(40.0, w - pad * 2.0), 30.0);
    }
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.textLabel.hidden = YES;
    [self cd_updateLabelsFromSpecifier:specifier];
}

- (void)setValue:(id)value {
    [super setValue:value];
    [self cd_updateValueBadge:[value floatValue]];
}

- (void)cd_updateLabelsFromSpecifier:(PSSpecifier *)specifier {
    self.titleLabelCustom.text = specifier.name ?: @"";
    if ([self.control isKindOfClass:[UISlider class]]) {
        UISlider *slider = (UISlider *)self.control;
        NSNumber *minNum = [specifier propertyForKey:@"min"];
        NSNumber *maxNum = [specifier propertyForKey:@"max"];
        if (minNum) slider.minimumValue = [minNum floatValue];
        if (maxNum) slider.maximumValue = [maxNum floatValue];
        [self cd_updateValueBadge:slider.value];
    }
}

- (void)cd_updateValueBadge:(float)val {
    NSString *suffix = [self.specifier propertyForKey:@"cdSuffix"] ?: @"";
    NSNumber *decimalsNum = [self.specifier propertyForKey:@"cdDecimals"];
    NSInteger decimals = decimalsNum ? [decimalsNum integerValue] : 2;
    BOOL asPercent = [[self.specifier propertyForKey:@"cdPercent"] boolValue];

    float displayVal = asPercent ? (val * 100.0f) : val;
    NSString *formatted = nil;
    if (decimals <= 0) {
        formatted = [NSString stringWithFormat:@"%.0f%@", displayVal, suffix];
    } else if (decimals == 1) {
        formatted = [NSString stringWithFormat:@"%.1f%@", displayVal, suffix];
    } else {
        formatted = [NSString stringWithFormat:@"%.2f%@", displayVal, suffix];
    }
    [self.valueButton setTitle:formatted forState:UIControlStateNormal];
}

- (void)cd_sliderDidChange:(UISlider *)slider {
    [self cd_updateValueBadge:slider.value];
}

- (void)cd_sliderDidFinish:(UISlider *)slider {
    [self cd_updateValueBadge:slider.value];
    if ([self respondsToSelector:@selector(controlChanged:)]) {
        [self controlChanged:slider];
    }
}

- (UIViewController *)cd_parentViewController {
    UIResponder *responder = self.nextResponder;
    while (responder) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            return (UIViewController *)responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

- (void)cd_promptExactValue {
    UISlider *slider = (UISlider *)self.control;
    if (![slider isKindOfClass:[UISlider class]]) return;

    UIViewController *vc = [self cd_parentViewController];
    if (!vc) return;

    NSString *title = self.specifier.name ?: @"Value";
    NSString *msg = [NSString stringWithFormat:@"%.2f – %.2f", slider.minimumValue, slider.maximumValue];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        textField.text = [NSString stringWithFormat:@"%.2f", slider.value];
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *raw = [alert.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"," withString:@"."];
        if (raw.length == 0) return;
        float entered = [raw floatValue];
        if (entered < slider.minimumValue) entered = slider.minimumValue;
        if (entered > slider.maximumValue) entered = slider.maximumValue;

        [slider setValue:entered animated:YES];
        [self cd_updateValueBadge:entered];
        if ([self respondsToSelector:@selector(controlChanged:)]) {
            [self controlChanged:slider];
        }
    }]];

    [vc presentViewController:alert animated:YES completion:nil];
}

@end
