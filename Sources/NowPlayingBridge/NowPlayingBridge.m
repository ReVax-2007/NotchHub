#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include "NowPlayingBridge.h"

// MediaRemote is private: everything is looked up at runtime.
typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetIsPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*GetClientFn)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*ClientStringFn)(id);
typedef Boolean (*SendFn)(uint32_t, CFDictionaryRef);
typedef void (*SetElapsedFn)(double);
typedef void (*GetClientsFn)(dispatch_queue_t, void (^)(CFArrayRef));
typedef Boolean (*SendToAppFn)(uint32_t, CFDictionaryRef, void *, CFStringRef, int, dispatch_queue_t, void *);
typedef void *(*OriginFn)(void);

static void *mr;
static GetInfoFn getInfo;
static GetIsPlayingFn getIsPlaying;
static GetClientFn getClient;
static ClientStringFn clientBundle, clientParentBundle;
static SendFn sendCommand;
static SetElapsedFn setElapsed;
static GetClientsFn getClients;
static SendToAppFn sendToApp;
static OriginFn localOrigin;
static dispatch_queue_t queue;
static NSString *lastArtworkKey;

static void emit(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id value(NSDictionary *info, NSString *key) {
    id v = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    return v == [NSNull null] ? nil : v;
}

/// Browsers play through helper processes; the parent is the app people know.
static NSString *appBundle(id client) {
    NSString *bundle = clientParentBundle ? (__bridge NSString *)clientParentBundle(client) : nil;
    if (!bundle.length && clientBundle) bundle = (__bridge NSString *)clientBundle(client);
    return bundle;
}

/// Every app with a media session, playing or paused: {"app": shown, "send": for commands}.
static void withSources(void (^next)(NSArray *)) {
    if (!getClients) return next(@[]);
    getClients(queue, ^(CFArrayRef raw) {
        NSMutableArray *sources = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (id client in (__bridge NSArray *)raw) {
            NSString *app = appBundle(client);
            NSString *send = clientBundle ? (__bridge NSString *)clientBundle(client) : app;
            if (!app.length || !send.length || [seen containsObject:app]) continue;
            [seen addObject:app];
            [sources addObject:@{@"app": app, @"send": send}];
        }
        next(sources);
    });
}

static void report(void) {
  withSources(^(NSArray *sources) {
    getClient(queue, ^(id client) {
        NSString *bundle = client ? appBundle(client) : nil;
        getIsPlaying(queue, ^(Boolean playing) {
            getInfo(queue, ^(CFDictionaryRef raw) {
                NSDictionary *info = (__bridge NSDictionary *)raw;
                NSMutableDictionary *out = [NSMutableDictionary dictionary];
                out[@"playing"] = playing ? @YES : @NO;
                out[@"sources"] = sources;
                if (bundle.length) out[@"bundle"] = bundle;
                for (NSString *key in @[@"Title", @"Artist", @"Album"]) {
                    id v = value(info, key);
                    if ([v isKindOfClass:[NSString class]]) out[key.lowercaseString] = v;
                }
                for (NSString *key in @[@"Duration", @"ElapsedTime", @"PlaybackRate"]) {
                    id v = value(info, key);
                    if ([v isKindOfClass:[NSNumber class]]) out[key.lowercaseString] = v;
                }
                NSDate *timestamp = value(info, @"Timestamp");
                if ([timestamp isKindOfClass:[NSDate class]]) out[@"timestamp"] = @(timestamp.timeIntervalSince1970);
                // Artwork only when the track changes: it can be hundreds of kilobytes.
                NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@", bundle, out[@"title"], out[@"artist"], out[@"album"]];
                NSData *art = value(info, @"ArtworkData");
                if ([art isKindOfClass:[NSData class]] && art.length && ![key isEqualToString:lastArtworkKey]) {
                    out[@"artwork"] = [art base64EncodedStringWithOptions:0];
                    lastArtworkKey = key;
                }
                emit(out);
            });
        });
    });
  });
}

static void readCommands(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char line[512];
        // One command per line: a MediaRemote command number, or "seek <seconds>".
        while (fgets(line, sizeof line, stdin)) {
            // "play <bundle id>": start that app's session, which makes it the one now playing.
            if (strncmp(line, "play ", 5) == 0) {
                NSString *bundle = [[NSString stringWithUTF8String:line + 5]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (sendToApp && localOrigin && bundle.length)
                    sendToApp(0, NULL, localOrigin(), (__bridge CFStringRef)bundle, 0, NULL, NULL);
                continue;
            }
            if (strncmp(line, "seek ", 5) == 0) {
                if (setElapsed) setElapsed(strtod(line + 5, NULL));
                continue;
            }
            uint32_t command = (uint32_t)strtoul(line, NULL, 10);
            if (sendCommand) sendCommand(command, NULL);
        }
        exit(0);  // the app closed the pipe: it quit or restarted the bridge
    });
}

void notchhub_now_playing_stream(void) {
    @autoreleasepool {
        mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        RegisterFn registerFn = mr ? (RegisterFn)dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        getInfo = mr ? (GetInfoFn)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        getIsPlaying = mr ? (GetIsPlayingFn)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        getClient = mr ? (GetClientFn)dlsym(mr, "MRMediaRemoteGetNowPlayingClient") : NULL;
        clientBundle = mr ? (ClientStringFn)dlsym(mr, "MRNowPlayingClientGetBundleIdentifier") : NULL;
        clientParentBundle = mr ? (ClientStringFn)dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier") : NULL;
        sendCommand = mr ? (SendFn)dlsym(mr, "MRMediaRemoteSendCommand") : NULL;
        setElapsed = mr ? (SetElapsedFn)dlsym(mr, "MRMediaRemoteSetElapsedTime") : NULL;
        getClients = mr ? (GetClientsFn)dlsym(mr, "MRMediaRemoteGetNowPlayingClients") : NULL;
        sendToApp = mr ? (SendToAppFn)dlsym(mr, "MRMediaRemoteSendCommandToApp") : NULL;
        localOrigin = mr ? (OriginFn)dlsym(mr, "MRMediaRemoteGetLocalOrigin") : NULL;
        if (!registerFn || !getInfo || !getIsPlaying || !getClient) {
            emit(@{@"error": @"MediaRemote is unavailable"});
            exit(2);
        }
        queue = dispatch_queue_create("dev.notchhub.now-playing", DISPATCH_QUEUE_SERIAL);
        registerFn(queue);
        for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil
                                                          usingBlock:^(NSNotification *note) { report(); }];
        }
        readCommands();
        report();
        [[NSRunLoop mainRunLoop] run];
    }
}
