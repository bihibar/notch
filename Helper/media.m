// Tells what every app is playing, and controls the one macOS considers current. macOS only answers these questions for its own programs, so Notch has
// the system's perl load this. It stays for as long as Notch does, asleep until a player says something changed.
//
// Prints a line of JSON for every change: all players, and which one is current. Each line it's sent is the number of a command,
// or "look". macOS passes every command to the current player, even one that's addressed to another.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

@interface NSObject (NotchMedia)
+ (id)localOrigin;
+ (id)localNowPlayingPlayerPath;
- (instancetype)initWithOrigin:(id)origin client:(id)client player:(id)player;
- (instancetype)initWithPlayerPath:(id)path;
- (void)requestNowPlayingInfoOnQueue:(dispatch_queue_t)queue completion:(void (^)(NSDictionary *info, id error))completion;
- (void)requestIsPlayingOnQueue:(dispatch_queue_t)queue completion:(void (^)(BOOL isPlaying, id error))completion;
- (void)requestNowPlayingItemArtworkOnQueue:(dispatch_queue_t)queue completion:(void (^)(id artwork, id error))completion;
@end

static Class Request;
static void (*getClients)(dispatch_queue_t, void (^)(NSArray *));
static Boolean (*sendCommand)(int, CFDictionaryRef);
static NSString *last;
/// The song each player's picture was sent for, and how often one was asked for.
static NSMutableDictionary<NSNumber *, NSString *> *pictured;
static NSMutableDictionary<NSString *, NSNumber *> *tries;
static BOOL isLooking, looksAgain;

static id value(id object, NSString *key) {
    @try { return [object valueForKeyPath:key]; } @catch (NSException *problem) { return nil; }
}

/// Small, since it's shown small. Read straight at that size, without unpacking the whole picture.
static NSString *thumbnail(NSData *data) {
    CGImageSourceRef source = data ? CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL) : NULL;
    if (!source) return nil;
    NSDictionary *options = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @176};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *small = [NSMutableData data];
    CGImageDestinationRef target = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)small, CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(target, image, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.8});
    BOOL isDone = CGImageDestinationFinalize(target);
    CFRelease(target);
    CGImageRelease(image);
    return isDone ? [small base64EncodedStringWithOptions:0] : nil;
}

static void print(NSDictionary *result) {
    NSData *data = [NSJSONSerialization isValidJSONObject:result] ? [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil] : nil;
    if (!data) return;
    printf("%s\n", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}

/// The song goes ahead; its picture follows on a line of its own.
static void picture(NSNumber *player, NSString *song, id request) {
    NSString *key = [NSString stringWithFormat:@"%@/%@", player, song];
    int count = tries[key].intValue;
    if ([pictured[player] isEqual:song] || count > 5) return;
    if (tries.count > 100) [tries removeAllObjects];
    tries[key] = @(count + 1);
    [request requestNowPlayingItemArtworkOnQueue:dispatch_get_main_queue() completion:^(id artwork, id error) {
        if ([pictured[player] isEqual:song]) return;
        NSData *data = value(artwork, @"imageData");
        NSString *small = thumbnail([data isKindOfClass:NSData.class] ? data : nil);
        if (small) {
            pictured[player] = song;
            print(@{@"player": player, @"song": song, @"art": small});
        } else {
            // Some players have it a little later.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * (count + 1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ picture(player, song, request); });
        }
    }];
}

static void look(void) {
    if (isLooking) { looksAgain = YES; return; }
    isLooking = YES;
    __block BOOL isDone = NO;
    void (^finish)(void) = ^{
        if (isDone) return;
        isDone = YES;
        isLooking = NO;
        if (looksAgain) { looksAgain = NO; look(); }
    };
    // A player that hangs doesn't hold up the others for good.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), finish);
    getClients(dispatch_get_main_queue(), ^(NSArray *clients) {
        dispatch_group_t group = dispatch_group_create();
        NSMutableArray<NSMutableDictionary *> *players = [NSMutableArray array];
        NSMutableDictionary *requests = [NSMutableDictionary dictionary];
        NSNumber *first = value([Request localNowPlayingPlayerPath], @"client.processIdentifier");
        id origin = [NSClassFromString(@"MROrigin") localOrigin];
        for (id client in clients) {
            NSNumber *player = value(client, @"processIdentifier");
            if (!player) continue;
            id path = [[NSClassFromString(@"MRPlayerPath") alloc] initWithOrigin:origin client:client player:nil];
            id request = path ? [[Request alloc] initWithPlayerPath:path] : nil;
            if (!request) continue;
            NSMutableDictionary *result = [@{@"player": player, @"isFirst": @([player isEqual:first]), @"isPlaying": @NO} mutableCopy];
            result[@"app"] = value(client, @"parentApplicationBundleIdentifier") ?: value(client, @"bundleIdentifier");
            requests[player] = request;
            [players addObject:result];
            dispatch_group_enter(group);
            [request requestNowPlayingInfoOnQueue:dispatch_get_main_queue() completion:^(NSDictionary *info, id error) {
                NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"], *artist = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
                if ([title isKindOfClass:NSString.class] && title.length) {
                    result[@"title"] = title;
                    if ([artist isKindOfClass:NSString.class]) result[@"artist"] = artist;
                    result[@"song"] = [NSString stringWithFormat:@"%@/%@/%@", title, artist, info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"]];
                }
                dispatch_group_leave(group);
            }];
            dispatch_group_enter(group);
            [request requestIsPlayingOnQueue:dispatch_get_main_queue() completion:^(BOOL isPlaying, id error) {
                result[@"isPlaying"] = @(isPlaying);
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            if (isDone) return;
            NSMutableArray *known = [NSMutableArray array];
            for (NSDictionary *player in players) if (player[@"title"]) [known addObject:player];
            [known sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"player" ascending:YES]]];
            for (NSNumber *old in pictured.allKeys) if (!requests[old]) [pictured removeObjectForKey:old];
            NSString *line = known.description;
            if (![line isEqual:last]) { last = line; print(@{@"players": known}); }
            for (NSDictionary *player in known) picture(player[@"player"], player[@"song"], requests[player[@"player"]]);
            finish();
        });
    });
}

__attribute__((visibility("default"))) void notch_media(void) {
    void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    Request = NSClassFromString(@"MRNowPlayingRequest");
    if (!remote || ![Request instancesRespondToSelector:@selector(requestIsPlayingOnQueue:completion:)]) return;
    void (*listen)(dispatch_queue_t) = dlsym(remote, "MRMediaRemoteRegisterForNowPlayingNotifications");
    getClients = dlsym(remote, "MRMediaRemoteGetNowPlayingClients");
    sendCommand = dlsym(remote, "MRMediaRemoteSendCommand");
    if (!getClients || !sendCommand) return;
    pictured = [NSMutableDictionary dictionary];
    tries = [NSMutableDictionary dictionary];
    if (listen) listen(dispatch_get_main_queue());
    static BOOL isPlanned;
    for (NSString *name in @[@"NowPlayingApplicationDidChange", @"PlayerNowPlayingInfoDidChange", @"PlayerIsPlayingDidChange", @"PlayerPlaybackStateDidChange"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:[NSString stringWithFormat:@"kMRMediaRemote%@Notification", name]
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                // Changes come in bursts.
                if (isPlanned) return;
                isPlanned = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ isPlanned = NO; look(); });
            }];
    }
    static dispatch_source_t input;
    input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(input, ^{
        char text[256];
        ssize_t count = read(STDIN_FILENO, text, sizeof text - 1);
        // Notch is gone.
        if (count <= 0) exit(0);
        text[count] = 0;
        for (char *line = strtok(text, "\n"); line; line = strtok(NULL, "\n")) {
            if (*line >= '0' && *line <= '9') sendCommand(atoi(line), NULL); else look();
        }
    });
    dispatch_resume(input);
    look();
    // Whatever loading left behind isn't needed while it waits.
    [NSRunLoop.mainRunLoop run];
}
