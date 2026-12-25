//
//  SCFavoritesManager.h
//  SoundCloud6
//
//  Local persistence for Favorites & Play History (no login required!).
//

#import <Foundation/Foundation.h>
#import "SCTrack.h"

extern NSString *const SCFavoritesDidChangeNotification;
extern NSString *const SCHistoryDidChangeNotification;

@interface SCFavoritesManager : NSObject

+ (instancetype)sharedManager;

- (NSArray *)favorites;
- (BOOL)isFavoriteTrack:(SCTrack *)track;
- (BOOL)toggleFavoriteTrack:(SCTrack *)track; // Returns YES if now favorited
- (void)addFavoriteTrack:(SCTrack *)track;
- (void)removeFavoriteTrack:(SCTrack *)track;
- (void)removeFavoriteAtIndex:(NSUInteger)index;
- (void)moveFavoriteFromIndex:(NSUInteger)fromIndex toIndex:(NSUInteger)toIndex;

- (NSArray *)recentHistory;
- (void)recordPlayedTrack:(SCTrack *)track;
- (void)clearHistory;

@end
