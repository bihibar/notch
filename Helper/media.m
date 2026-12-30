// Tells what's playing, and controls it. macOS only answers these questions for its own programs, so Notch has the system's perl
// load this. It stays for as long as Notch does, asleep until a player says something changed.
//
// Prints a line of JSON for every change. Each line it's sent is the number of a command for the player, or "look".
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

@interface NSObject (NotchMedia)
+ (id)localNowPlayingItem;
+ (id)localNowPlayingPlayerPath;
+ (BOOL)localIsPlaying;
- (instancetype)initWithPlayerPath:(id)path;
- (void)requestNowPlayingItemArtworkOnQueue:(dispatch_queue_t)queue completion:(void (^)(id artwork, id error))completion;
@end

static Class Request;
static NSString *last;
/// The song whose picture was sent, or is being asked for.
static NSString *pictured, *asked;
static NSInteger tries;
static BOOL isWaiting;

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

static void say(NSDictionary *result) {
    NSData *data = [NSJSONSerialization isValidJSONObject:result] ? [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil] : nil;
    NSString *line = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{}";
    if ([line isEqual:last]) return;
    last = line;
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

static void look(void) {
    @autoreleasepool {
        NSDictionary *info = value([Request localNowPlayingItem], @"nowPlayingInfo");
        NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        if (![title isKindOfClass:NSString.class] || !title.length) { say(@{}); return; }
        id path = [Request localNowPlayingPlayerPath];
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        result[@"title"] = title;
        result[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
        result[@"app"] = value(path, @"client.parentApplicationBundleIdentifier") ?: value(path, @"client.bundleIdentifier");
        result[@"isPlaying"] = @([Request localIsPlaying]);
        NSString *song = [NSString stringWithFormat:@"%@/%@/%@", title, result[@"artist"], info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"]];
        // The song goes ahead; its picture follows.
        say(result);
        if ([song isEqual:pictured]) return;
        if (![song isEqual:asked]) { asked = song; tries = 0; } else if (isWaiting) return;
        if (tries++ > 5 || ![Request instancesRespondToSelector:@selector(requestNowPlayingItemArtworkOnQueue:completion:)]) return;
        isWaiting = YES;
        [[[Request alloc] initWithPlayerPath:path] requestNowPlayingItemArtworkOnQueue:dispatch_get_main_queue() completion:^(id artwork, id error) {
            isWaiting = NO;
            // Moved on in the meantime.
            if (![song isEqual:asked]) { look(); return; }
            NSData *data = value(artwork, @"imageData");
            result[@"art"] = thumbnail([data isKindOfClass:NSData.class] ? data : nil);
            if (result[@"art"]) {
                pictured = song;
                result[@"isPlaying"] = @([Request localIsPlaying]);
                say(result);
            } else {
                // Some players have it a little later.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * tries * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if ([song isEqual:asked]) look(); });
            }
        }];
    }
}

__attribute__((visibility("default"))) void notch_media(void) {
    void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    Request = NSClassFromString(@"MRNowPlayingRequest");
    if (!remote || ![Request respondsToSelector:@selector(localNowPlayingItem)]) return;
    void (*listen)(dispatch_queue_t) = dlsym(remote, "MRMediaRemoteRegisterForNowPlayingNotifications");
    Boolean (*command)(int, CFDictionaryRef) = dlsym(remote, "MRMediaRemoteSendCommand");
    if (listen) listen(dispatch_get_main_queue());
    static BOOL isPlanned;
    for (NSString *name in @[@"InfoDidChange", @"ApplicationDidChange", @"ApplicationIsPlayingDidChange"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:[NSString stringWithFormat:@"kMRMediaRemoteNowPlaying%@Notification", name]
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
            if (*line >= '0' && *line <= '9' && command) command(atoi(line), NULL); else look();
        }
    });
    dispatch_resume(input);
    look();
    // Whatever loading left behind isn't needed while it waits.
    [NSRunLoop.mainRunLoop run];
}
