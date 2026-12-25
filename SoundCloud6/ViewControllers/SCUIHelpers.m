//
//  SCUIHelpers.m
//  SoundCloud6
//

#import "SCUIHelpers.h"
#import <math.h>

@implementation SCUIHelpers

+ (UIColor *)soundCloudOrange {
    return [UIColor colorWithRed:1.00f green:0.33f blue:0.00f alpha:1.0f]; // #FF5500
}

+ (UIColor *)darkBarColor {
    return [UIColor colorWithRed:0.14f green:0.14f blue:0.15f alpha:1.0f];
}

+ (UIColor *)playerBackgroundColor {
    return [UIColor colorWithRed:0.10f green:0.10f blue:0.12f alpha:1.0f];
}

+ (UIImage *)tabIconSearch {
    CGSize size = CGSizeMake(24.0f, 24.0f);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor whiteColor] setStroke];
    CGContextSetLineWidth(ctx, 2.4f);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(3.0f, 3.0f, 13.0f, 13.0f));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextMoveToPoint(ctx, 14.5f, 14.5f);
    CGContextAddLineToPoint(ctx, 21.0f, 21.0f);
    CGContextStrokePath(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)tabIconFavorites {
    return [self heartImageFilled:YES size:24.0f color:[UIColor whiteColor]];
}

+ (UIImage *)tabIconSettings {
    CGSize size = CGSizeMake(24.0f, 24.0f);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor whiteColor] setStroke];
    [[UIColor whiteColor] setFill];
    CGContextSetLineWidth(ctx, 2.2f);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(6.0f, 6.0f, 12.0f, 12.0f));
    CGContextStrokeEllipseInRect(ctx, CGRectMake(10.0f, 10.0f, 4.0f, 4.0f));
    for (int i = 0; i < 8; i++) {
        CGFloat angle = (CGFloat)(i * M_PI / 4.0);
        CGFloat cx = 12.0f + cosf(angle) * 8.5f;
        CGFloat cy = 12.0f + sinf(angle) * 8.5f;
        CGContextFillEllipseInRect(ctx, CGRectMake(cx - 1.8f, cy - 1.8f, 3.6f, 3.6f));
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)heartImageFilled:(BOOL)filled size:(CGFloat)size color:(UIColor *)color {
    CGSize sz = CGSizeMake(size, size);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    CGFloat w = size;
    CGFloat h = size;
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, w * 0.50f, h * 0.84f);
    CGPathAddCurveToPoint(path, NULL,
                          w * 0.08f, h * 0.56f,
                          w * 0.08f, h * 0.16f,
                          w * 0.30f, h * 0.16f);
    CGPathAddCurveToPoint(path, NULL,
                          w * 0.42f, h * 0.16f,
                          w * 0.50f, h * 0.28f,
                          w * 0.50f, h * 0.34f);
    CGPathAddCurveToPoint(path, NULL,
                          w * 0.50f, h * 0.28f,
                          w * 0.58f, h * 0.16f,
                          w * 0.70f, h * 0.16f);
    CGPathAddCurveToPoint(path, NULL,
                          w * 0.92f, h * 0.16f,
                          w * 0.92f, h * 0.56f,
                          w * 0.50f, h * 0.84f);
    CGPathCloseSubpath(path);

    CGContextAddPath(ctx, path);
    if (filled) {
        [color setFill];
        CGContextFillPath(ctx);
    } else {
        [color setStroke];
        CGContextSetLineWidth(ctx, MAX(1.8f, size * 0.08f));
        CGContextStrokePath(ctx);
    }
    CGPathRelease(path);

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)playIconWithSize:(CGFloat)size color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setFill];
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.28f, size * 0.16f);
    CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.50f);
    CGContextAddLineToPoint(ctx, size * 0.28f, size * 0.84f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)pauseIconWithSize:(CGFloat)size color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setFill];
    CGFloat barW = size * 0.22f;
    CGFloat barH = size * 0.66f;
    CGFloat y = size * 0.17f;
    CGContextFillRect(ctx, CGRectMake(size * 0.22f, y, barW, barH));
    CGContextFillRect(ctx, CGRectMake(size * 0.56f, y, barW, barH));
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)nextIconWithSize:(CGFloat)size color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setFill];
    // Left triangle
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.12f, size * 0.22f);
    CGContextAddLineToPoint(ctx, size * 0.48f, size * 0.50f);
    CGContextAddLineToPoint(ctx, size * 0.12f, size * 0.78f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    // Right triangle
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.44f, size * 0.22f);
    CGContextAddLineToPoint(ctx, size * 0.78f, size * 0.50f);
    CGContextAddLineToPoint(ctx, size * 0.44f, size * 0.78f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    // End bar
    CGContextFillRect(ctx, CGRectMake(size * 0.78f, size * 0.22f, size * 0.11f, size * 0.56f));
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)prevIconWithSize:(CGFloat)size color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setFill];
    // Start bar
    CGContextFillRect(ctx, CGRectMake(size * 0.11f, size * 0.22f, size * 0.11f, size * 0.56f));
    // Left triangle
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.56f, size * 0.22f);
    CGContextAddLineToPoint(ctx, size * 0.22f, size * 0.50f);
    CGContextAddLineToPoint(ctx, size * 0.56f, size * 0.78f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    // Right triangle
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.88f, size * 0.22f);
    CGContextAddLineToPoint(ctx, size * 0.52f, size * 0.50f);
    CGContextAddLineToPoint(ctx, size * 0.88f, size * 0.78f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)shuffleIconWithSize:(CGFloat)size color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineWidth(ctx, MAX(1.8f, size * 0.09f));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // Top-left to bottom-right
    CGContextMoveToPoint(ctx, size * 0.14f, size * 0.30f);
    CGContextAddLineToPoint(ctx, size * 0.36f, size * 0.30f);
    CGContextAddLineToPoint(ctx, size * 0.64f, size * 0.70f);
    CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.70f);
    CGContextStrokePath(ctx);

    // Bottom-left to top-right
    CGContextMoveToPoint(ctx, size * 0.14f, size * 0.70f);
    CGContextAddLineToPoint(ctx, size * 0.36f, size * 0.70f);
    CGContextAddLineToPoint(ctx, size * 0.64f, size * 0.30f);
    CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.30f);
    CGContextStrokePath(ctx);

    // Arrowheads
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.76f, size * 0.20f);
    CGContextAddLineToPoint(ctx, size * 0.90f, size * 0.30f);
    CGContextAddLineToPoint(ctx, size * 0.76f, size * 0.40f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.76f, size * 0.60f);
    CGContextAddLineToPoint(ctx, size * 0.90f, size * 0.70f);
    CGContextAddLineToPoint(ctx, size * 0.76f, size * 0.80f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)repeatIconWithSize:(CGFloat)size color:(UIColor *)color badgeOne:(BOOL)badgeOne {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineWidth(ctx, MAX(1.8f, size * 0.09f));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // Top loop line
    CGContextMoveToPoint(ctx, size * 0.20f, size * 0.46f);
    CGContextAddLineToPoint(ctx, size * 0.20f, size * 0.28f);
    CGContextAddLineToPoint(ctx, size * 0.78f, size * 0.28f);
    CGContextStrokePath(ctx);

    // Top right arrow
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.70f, size * 0.18f);
    CGContextAddLineToPoint(ctx, size * 0.86f, size * 0.28f);
    CGContextAddLineToPoint(ctx, size * 0.70f, size * 0.38f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    // Bottom loop line
    CGContextMoveToPoint(ctx, size * 0.80f, size * 0.54f);
    CGContextAddLineToPoint(ctx, size * 0.80f, size * 0.72f);
    CGContextAddLineToPoint(ctx, size * 0.22f, size * 0.72f);
    CGContextStrokePath(ctx);

    // Bottom left arrow
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, size * 0.30f, size * 0.62f);
    CGContextAddLineToPoint(ctx, size * 0.14f, size * 0.72f);
    CGContextAddLineToPoint(ctx, size * 0.30f, size * 0.82f);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    if (badgeOne) {
        UIFont *font = [UIFont boldSystemFontOfSize:size * 0.36f];
        NSString *one = @"1";
        CGSize textSz = [one sizeWithFont:font];
        [one drawAtPoint:CGPointMake((size - textSz.width) * 0.5f, (size - textSz.height) * 0.5f)
                withFont:font];
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@end
