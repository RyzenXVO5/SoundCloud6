//
//  SCFavoritesManager.m
//  SoundCloud6
//

#import "SCFavoritesManager.h"
#import "SCImageLoader.h"

NSString *const SCFavoritesDidChangeNotification = @"SCFavoritesDidChangeNotification";
NSString *const SCHistoryDidChangeNotification   = @"SCHistoryDidChangeNotification";

static const NSUInteger kMaxHistoryCount = 40;

@interface SCFavoritesManager ()
@property (nonatomic, strong) NSMutableArray *favoriteTracks;
@property (nonatomic, strong) NSMutableArray *historyTracks;
@property (nonatomic, copy) NSString *favoritesPath;
@property (nonatomic, copy) NSString *historyPath;
@end

@implementation SCFavoritesManager

+ (instancetype)sharedManager {
    static SCFavoritesManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SCFavoritesManager alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
        _favoritesPath = [docs stringByAppendingPathComponent:@"favorites.json"];
        _historyPath = [docs stringByAppendingPathComponent:@"history.json"];
        _favoriteTracks = [self loadTracksFromPath:_favoritesPath];
        _historyTracks = [self loadTracksFromPath:_historyPath];
    }
    return self;
}

#pragma mark - Persistence

- (NSMutableArray *)loadTracksFromPath:(NSString *)path {
    NSMutableArray *result = [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) return result;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([json isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)json) {
            SCTrack *t = [SCTrack trackFromSavedDictionary:item];
            if (t) [result addObject:t];
        }
    }
    return result;
}

- (void)saveTracks:(NSArray *)tracks toPath:(NSString *)path {
    NSMutableArray *serialized = [NSMutableArray arrayWithCapacity:tracks.count];
    for (SCTrack *t in tracks) {
        [serialized addObject:[t toSavedDictionary]];
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:serialized options:NSJSONWritingPrettyPrinted error:&err];
    if (data && !err) {
        [data writeToFile:path atomically:YES];
    }
}

#pragma mark - Favorites

- (NSArray *)favorites {
    return [self.favoriteTracks copy];
}

- (NSInteger)indexOfFavoriteTrack:(SCTrack *)track {
    if (!track) return NSNotFound;
    for (NSUInteger i = 0; i < self.favoriteTracks.count; i++) {
        if ([self.favoriteTracks[i] isEqualToTrack:track]) {
            return (NSInteger)i;
        }
    }
    return NSNotFound;
}

- (BOOL)isFavoriteTrack:(SCTrack *)track {
    return [self indexOfFavoriteTrack:track] != NSNotFound;
}

- (BOOL)toggleFavoriteTrack:(SCTrack *)track {
    if (!track) return NO;
    if ([self isFavoriteTrack:track]) {
        [self removeFavoriteTrack:track];
        return NO;
    } else {
        [self addFavoriteTrack:track];
        return YES;
    }
}

- (void)addFavoriteTrack:(SCTrack *)track {
    if (!track) return;
    NSInteger existingIdx = [self indexOfFavoriteTrack:track];
    SCTrack *copy = [track copy];
    copy.favoritedAt = [NSDate date];

    if (existingIdx != NSNotFound) {
        [self.favoriteTracks replaceObjectAtIndex:(NSUInteger)existingIdx withObject:copy];
    } else {
        [self.favoriteTracks insertObject:copy atIndex:0];
    }
    [self saveTracks:self.favoriteTracks toPath:self.favoritesPath];
    [[SCImageLoader sharedLoader] pinArtworkForFavoriteTrack:copy];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCFavoritesDidChangeNotification object:self];
}

- (void)removeFavoriteTrack:(SCTrack *)track {
    NSInteger idx = [self indexOfFavoriteTrack:track];
    if (idx != NSNotFound) {
        [self removeFavoriteAtIndex:(NSUInteger)idx];
    }
}

- (void)removeFavoriteAtIndex:(NSUInteger)index {
    if (index >= self.favoriteTracks.count) return;
    SCTrack *removed = self.favoriteTracks[index];
    [self.favoriteTracks removeObjectAtIndex:index];
    [self saveTracks:self.favoriteTracks toPath:self.favoritesPath];
    [[SCImageLoader sharedLoader] unpinArtworkForFavoriteTrack:removed];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCFavoritesDidChangeNotification object:self];
}

- (void)moveFavoriteFromIndex:(NSUInteger)fromIndex toIndex:(NSUInteger)toIndex {
    if (fromIndex >= self.favoriteTracks.count || toIndex >= self.favoriteTracks.count || fromIndex == toIndex) {
        return;
    }
    SCTrack *item = self.favoriteTracks[fromIndex];
    [self.favoriteTracks removeObjectAtIndex:fromIndex];
    [self.favoriteTracks insertObject:item atIndex:toIndex];
    [self saveTracks:self.favoriteTracks toPath:self.favoritesPath];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCFavoritesDidChangeNotification object:self];
}

#pragma mark - History

- (NSArray *)recentHistory {
    return [self.historyTracks copy];
}

- (void)recordPlayedTrack:(SCTrack *)track {
    if (!track) return;
    for (NSInteger i = (NSInteger)self.historyTracks.count - 1; i >= 0; i--) {
        if ([self.historyTracks[(NSUInteger)i] isEqualToTrack:track]) {
            [self.historyTracks removeObjectAtIndex:(NSUInteger)i];
        }
    }
    [self.historyTracks insertObject:[track copy] atIndex:0];
    while (self.historyTracks.count > kMaxHistoryCount) {
        [self.historyTracks removeLastObject];
    }
    [self saveTracks:self.historyTracks toPath:self.historyPath];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCHistoryDidChangeNotification object:self];
}

- (void)clearHistory {
    [self.historyTracks removeAllObjects];
    [self saveTracks:self.historyTracks toPath:self.historyPath];
    [[NSNotificationCenter defaultCenter] postNotificationName:SCHistoryDidChangeNotification object:self];
}

@end
