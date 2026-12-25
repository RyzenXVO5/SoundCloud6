//
//  SCUIHelpers.h
//  SoundCloud6
//
//  Theme colors and crisp Retina-ready CoreGraphics icons for iOS 6.1.3
//  (avoids Unicode glyphs missing from iOS 6 fonts).
//

#import <UIKit/UIKit.h>

@interface SCUIHelpers : NSObject

+ (UIColor *)soundCloudOrange;
+ (UIColor *)darkBarColor;
+ (UIColor *)playerBackgroundColor;

+ (UIImage *)tabIconSearch;
+ (UIImage *)tabIconFavorites;
+ (UIImage *)tabIconSettings;

+ (UIImage *)heartImageFilled:(BOOL)filled size:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)playIconWithSize:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)pauseIconWithSize:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)nextIconWithSize:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)prevIconWithSize:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)shuffleIconWithSize:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)repeatIconWithSize:(CGFloat)size color:(UIColor *)color badgeOne:(BOOL)badgeOne;

@end
